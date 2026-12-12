import XCTest
@testable import FitLog

/// ヘルスケアの変更監視が、ホームへ戻るたびに増えないことを確かめる（ジャービスのレビュー指摘）。
@MainActor
final class HealthKitServiceTests: XCTestCase {

    func testStartObservingTwiceDoesNotDuplicateQueries() throws {
        let service = HealthKitService()
        try XCTSkipUnless(service.isAvailable, "この環境ではヘルスケアを使えない")
        service.startObserving {}
        let first = service.observerCount
        XCTAssertEqual(first, HealthKitService.readTypes.count)
        service.startObserving {}
        XCTAssertEqual(service.observerCount, first)
        service.stopObserving()
        XCTAssertEqual(service.observerCount, 0)
    }
}
