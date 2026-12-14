import ActivityKit
import Foundation

/// The widget receives only countdown timing, not workout history or exercise names.
struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let startsAt: Date
        let endsAt: Date

        var countdown: ClosedRange<Date> { startsAt...max(startsAt, endsAt) }
    }
}
