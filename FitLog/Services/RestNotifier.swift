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
/// 休憩を始めるたびに前の予約を取り消して、終了時刻に1件だけ予約する。
struct RestNotifier {
    static let identifier = "rest-timer"
    var center: NotificationScheduling = SystemNotificationCenter()

    /// 通知の文面。
    static func content(exerciseName: String?) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "休憩終了"
        content.body = exerciseName.map { "\($0)の次のセットを始めましょう。" } ?? "次のセットを始めましょう。"
        content.sound = .default
        return content
    }

    /// 休憩の終了に通知を予約する。設定がオフ・0秒・許可がないときは予約しない（前の予約は取り消す）。
    /// 予約したら true。
    @discardableResult
    func schedule(seconds: Int, exerciseName: String?, enabled: Bool) async -> Bool {
        center.removePending(identifiers: [Self.identifier])
        guard enabled, seconds > 0, await center.requestAuthorization() else { return false }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
        let request = UNNotificationRequest(identifier: Self.identifier,
                                            content: Self.content(exerciseName: exerciseName), trigger: trigger)
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }

    /// 休憩を止めたとき・トレーニングを終えたときに予約を取り消す。
    func cancel() {
        center.removePending(identifiers: [Self.identifier])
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
