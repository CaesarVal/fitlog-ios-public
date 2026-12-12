import Foundation
import UserNotifications

/// 通知の予約先（テストで差し替える）。
protocol NotificationScheduling {
    func requestAuthorization() async -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func removePending(identifiers: [String])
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
}

/// 休憩タイマーの終了通知（SPEC.md §8、S23。本作の通知はこれだけ）。
/// - 通知は休憩の終了時刻に合わせる。許可を待っていた時間は差し引く（待つ間に終了時刻を過ぎたら出さない）。
/// - 予約ごとに別の識別子を使い、世代番号で管理する。取り消しや新しい休憩の開始のあとに、
///   前の休憩の予約処理が遅れて終わっても、その予約は登録しない（登録の途中なら、登録後にその1件だけ取り除く）。
@MainActor
final class RestNotifier {
    static let identifierPrefix = "rest-timer"
    private let center: NotificationScheduling
    private let now: () -> Date
    /// 予約・取り消しのたびに進める。処理の途中で変わっていたら、その処理は古い。
    private(set) var generation = 0
    /// 登録済みの予約の識別子（取り消すときに使う）。
    private(set) var scheduledIds: Set<String> = []

    init(center: NotificationScheduling = SystemNotificationCenter(), now: @escaping () -> Date = Date.init) {
        self.center = center
        self.now = now
    }

    /// 通知の文面。
    nonisolated static func content(exerciseName: String?) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "休憩終了"
        content.body = exerciseName.map { "\($0)の次のセットを始めましょう。" } ?? "次のセットを始めましょう。"
        content.sound = .default
        return content
    }

    /// 休憩の終了時刻（endDate）に通知を予約する。前の予約は取り消す。
    /// 設定がオフ・終了時刻を過ぎている・許可がない・途中で取り消されたときは予約しない。予約したら true。
    @discardableResult
    func schedule(until endDate: Date?, exerciseName: String?, enabled: Bool) async -> Bool {
        removeAll()
        let mine = generation
        guard enabled, let endDate, endDate > now() else { return false }
        let granted = await center.requestAuthorization()
        // 許可を待つ間に取り消された・別の休憩が始まった
        guard granted, mine == generation else { return false }
        // 許可を待った時間を差し引いて、終了時刻に合わせる
        let interval = endDate.timeIntervalSince(now())
        guard interval >= 1 else { return false }
        let id = "\(Self.identifierPrefix)-\(mine)"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: Self.content(exerciseName: exerciseName), trigger: trigger)
        do {
            try await center.add(request)
        } catch {
            return false
        }
        // 登録している間に取り消された・別の休憩が始まった：この1件だけ取り除く
        guard mine == generation else {
            center.removePending(identifiers: [id])
            return false
        }
        scheduledIds.insert(id)
        return true
    }

    /// 休憩を止めたとき・トレーニングを終えたとき・記録を消したときに予約を取り消す。
    func cancel() {
        removeAll()
    }

    /// 世代を進め、登録済みの予約をすべて取り除く。
    private func removeAll() {
        generation += 1
        center.removePending(identifiers: Array(scheduledIds).sorted() + [Self.identifierPrefix])
        scheduledIds.removeAll()
    }
}

/// アプリを開いている間も、休憩終了の通知をバナーと音で出す。
final class ForegroundNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
