import XCTest
@testable import FitLog

final class RestActivityWidgetTests: XCTestCase {
    func testCountdownRangeUsesTheSharedDeadline() {
        let start = Date(timeIntervalSince1970: 100)
        let end = start.addingTimeInterval(90)
        let state = RestActivityAttributes.ContentState(startsAt: start, endsAt: end)
        XCTAssertEqual(state.countdown, start...end)
    }

    func testHostAppEmbedsLiveActivityWidget() throws {
        let host = Bundle.main
        XCTAssertEqual(host.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool, true)
        let plugins = try XCTUnwrap(host.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: plugins.appendingPathComponent("FitLogRestActivity.appex")))
        let extensionInfo = widget.object(forInfoDictionaryKey: "NSExtension") as? [String: Any]
        XCTAssertEqual(extensionInfo?["NSExtensionPointIdentifier"] as? String, "com.apple.widgetkit-extension")
        XCTAssertEqual(widget.bundleIdentifier, host.bundleIdentifier.map { $0 + ".RestActivity" })
    }
}
