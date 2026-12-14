import ActivityKit
import Foundation
import UIKit

@MainActor
protocol RestCountdownLiveDisplaying {
    func setEndDate(_ date: Date?)
}

/// Live Activity uses the very same deadline as the rest timer. The system renders the
/// countdown even while the app is suspended; no periodic updates or push server needed.
@MainActor
final class RestCountdownLiveActivity: RestCountdownLiveDisplaying {
    static let shared = RestCountdownLiveActivity()

    private typealias Live = Activity<RestActivityAttributes>
    private var endDate: Date?
    private var operation: Task<Void, Never>?
    private var expiration: Task<Void, Never>?
    private var revision = 0

    func setEndDate(_ date: Date?) {
        guard date != endDate || (date == nil && !Live.activities.isEmpty) else { return }
        endDate = date
        revision += 1
        let currentRevision = revision
        expiration?.cancel()
        expiration = nil

        let previous = operation
        operation = Task { [weak self] in
            await previous?.value
            guard let self, self.revision == currentRevision else { return }

            let now = Date()
            guard let date, date > now, ActivityAuthorizationInfo().areActivitiesEnabled else {
                await self.endActivities()
                return
            }

            let content = ActivityContent(
                state: RestActivityAttributes.ContentState(startsAt: now, endsAt: date),
                staleDate: date
            )
            let activities = Live.activities.filter { $0.activityState == .active || $0.activityState == .stale }
            if let active = activities.first {
                await active.update(content)
                for old in activities.dropFirst() {
                    await old.end(nil, dismissalPolicy: .immediate)
                }
            } else if UIApplication.shared.applicationState == .active {
                // A refused ActivityKit request must not prevent the workout timer or notification.
                _ = try? Live.request(attributes: RestActivityAttributes(), content: content, pushType: nil)
            }
        }

        if let date, date > Date() {
            expiration = Task { [weak self] in
                let seconds = max(0, date.timeIntervalSinceNow)
                do {
                    try await Task.sleep(for: .seconds(seconds))
                } catch {
                    return
                }
                guard let self, self.revision == currentRevision else { return }
                self.setEndDate(nil)
            }
        }
    }

    /// On return, also discard expired activities left behind when the app was suspended.
    func clearExpiredOnForeground() {
        if let endDate, endDate <= Date() {
            setEndDate(nil)
        } else if endDate == nil {
            // A relaunch can leave an old live activity, not a running in-app timer.
            setEndDate(nil)
        }
    }

    private func endActivities() async {
        for activity in Live.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
