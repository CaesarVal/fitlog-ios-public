import Foundation
import UserNotifications

/// 通知の予約先（テストで差し替える）。
protocol NotificationScheduling {
    func requestAuthorization() async -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func removePending(identifiers: [String])
    /// 登録済み（まだ届いていない）通知の識別子。
    func pendingIdentifiers() async -> [String]
}

/// 端末の通知センター。
struct SystemNotificationCenter: NotificationScheduling {
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await UNUserNotificationCenter.current().add(request)
    }

    func removePending(identifiers: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func pendingIdentifiers() async -> [String] {
        await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
    }
}

/// 休憩タイマーの終了通知（SPEC.md §8、S23。本作の通知はこれだけ）。
/// - 通知は休憩の終了時刻に合わせる。許可を待っていた時間は差し引く（待つ間に終了時刻を過ぎたら出さない）。
/// - アプリでは `shared` の1つだけを使う。編集画面を閉じて開き直しても、同じ予約を取り消せる。
/// - 予約ごとに UUID の識別子を使う（以前の起動や別のインスタンスの予約と重ならない）。
/// - 取り消し・新しい休憩の開始では、自分の予約に加えて、通知センターに残っている休憩通知
///   （以前の起動の予約など）も取り除く。いま登録中・登録済みの自分の予約は残す。
/// - 世代番号で古い予約処理を捨てる。取り消しや新しい休憩の開始のあとに、前の休憩の予約処理が
///   遅れて終わっても、その予約は登録しない（登録の途中なら、登録後にその1件だけ取り除く）。
@MainActor
final class RestNotifier {
    nonisolated static let identifierPrefix = "rest-timer"
    static let shared = RestNotifier()

    private let center: NotificationScheduling
    private let now: () -> Date
    private let makeId: () -> String
    /// 予約・取り消しのたびに進める。処理の途中で変わっていたら、その処理は古い。
    private(set) var generation = 0
    /// いま有効な自分の予約の識別子（登録中を含む）。残っている休憩通知を掃除するときに残す。
    private(set) var liveIds: Set<String> = []
    /// 直近の掃除（テストで終わりを待つため）。
    private(set) var sweepTask: Task<Void, Never>?

    init(center: NotificationScheduling = SystemNotificationCenter(), now: @escaping () -> Date = Date.init,
         makeId: @escaping () -> String = { "\(RestNotifier.identifierPrefix)-\(UUID().uuidString)" }) {
        self.center = center
        self.now = now
        self.makeId = makeId
    }

    /// 通知の文面。アラーム音をオフにしていれば音なしの通知にする。
    nonisolated static func content(exerciseName: String?, sound: Bool = true) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "休憩終了"
        content.body = exerciseName.map { "\($0)の次のセットを始めましょう。" } ?? "次のセットを始めましょう。"
        content.sound = sound ? .default : nil
        return content
    }

    /// 休憩の終了時刻（endDate）に通知を予約する。前の予約は取り消す。
    /// 設定がオフ・終了時刻を過ぎている・許可がない・途中で取り消されたときは予約しない。予約したら true。
    @discardableResult
    func schedule(until endDate: Date?, exerciseName: String?, enabled: Bool, sound: Bool = true) async -> Bool {
        removeAll()
        let mine = generation
        await sweepTask?.value
        guard enabled, let endDate, endDate > now() else { return false }
        let granted = await center.requestAuthorization()
        // 許可を待つ間に取り消された・別の休憩が始まった
        guard granted, mine == generation else { return false }
        // 許可を待った時間を差し引いて、終了時刻に合わせる
        let interval = endDate.timeIntervalSince(now())
        guard interval >= 1 else { return false }
        let id = makeId()
        liveIds.insert(id)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: Self.content(exerciseName: exerciseName, sound: sound), trigger: trigger)
        do {
            try await center.add(request)
        } catch {
            liveIds.remove(id)
            return false
        }
        // 登録している間に取り消された・別の休憩が始まった：この1件だけ取り除く
        guard mine == generation else {
            liveIds.remove(id)
            center.removePending(identifiers: [id])
            return false
        }
        return true
    }

    /// 休憩を止めたとき・トレーニングを終えたとき・記録を消したときに予約を取り消す。
    func cancel() {
        removeAll()
    }

    /// 世代を進め、自分の予約を取り除き、通知センターに残っている休憩通知も掃除する。
    private func removeAll() {
        generation += 1
        center.removePending(identifiers: Array(liveIds).sorted() + [Self.identifierPrefix])
        liveIds.removeAll()
        let previous = sweepTask
        sweepTask = Task { [center] in
            await previous?.value
            let stale = await center.pendingIdentifiers().filter { id in
                id.hasPrefix(Self.identifierPrefix) && !self.liveIds.contains(id)
            }
            if !stale.isEmpty { center.removePending(identifiers: stale) }
        }
    }
}

/// アプリを開いている間の休憩終了の通知。バナーだけを出し、音はアプリのアラーム（RestAlarm）が鳴らす
/// （通知の音とアラーム音が二重に鳴らないようにする）。
final class ForegroundNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotificationDelegate()

    /// 前面で届いた通知の出し方。休憩通知は音なしのバナー、それ以外はバナーと音。
    static func presentationOptions(for identifier: String) -> UNNotificationPresentationOptions {
        identifier.hasPrefix(RestNotifier.identifierPrefix) ? [.banner, .list] : [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(Self.presentationOptions(for: notification.request.identifier))
    }
}
