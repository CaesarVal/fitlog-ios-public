import XCTest
@testable import FitLog

/// S03 の読み込み：日付の切替中に古い応答で上書きしない、取得エラーを「データなし」と区別する（ジャービスのレビュー指摘）。
@MainActor
final class BodyRecordModelTests: XCTestCase {

    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return cal
    }()

    private func at(_ day: Int, _ hour: Int = 7) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    /// 応答を好きな順番で返せる取得役。
    @MainActor
    private final class ControlledFetcher {
        var pending: [Date: CheckedContinuation<[BodyReading], Error>] = [:]

        func fetch(_ day: Date) async throws -> [BodyReading] {
            try await withCheckedThrowingContinuation { pending[day] = $0 }
        }

        func waitFor(_ day: Date) async {
            while pending[day] == nil { await Task.yield() }
        }

        func respond(_ day: Date, with readings: [BodyReading]) {
            pending.removeValue(forKey: day)?.resume(returning: readings)
        }
    }

    private struct FetchFailed: Error {}

    /// 前の日の応答があとから届いても、表示中の日の記録を上書きしない。
    func testStaleResponseDoesNotOverwriteNewDay() async {
        let fetcher = ControlledFetcher()
        let day11 = calendar.startOfDay(for: at(11)), day12 = calendar.startOfDay(for: at(12))
        let model = BodyRecordModel(day: day11, calendar: calendar) { try await fetcher.fetch($0) }

        let first = Task { await model.reload() }
        await fetcher.waitFor(day11)
        let second = Task { await model.select(day: day12) }
        await fetcher.waitFor(day12)

        // 切替中は前の日の記録を共有に出さない
        XCTAssertNil(model.shareable)

        fetcher.respond(day12, with: [BodyReading(date: at(12), metric: .weight, value: 71.0)])
        await second.value
        fetcher.respond(day11, with: [BodyReading(date: at(11), metric: .weight, value: 75.0)])
        await first.value

        XCTAssertEqual(model.day, day12)
        XCTAssertEqual(model.record?.latest(.weight)?.value, 71.0)
        XCTAssertEqual(model.shareable?.day, day12)
    }

    /// 取得に失敗したら「失敗」として出し、空の記録（データなし）とは区別する。共有もできない。
    func testFetchErrorIsDistinctFromNoData() async {
        let failing = BodyRecordModel(day: at(12), calendar: calendar) { _ in throw FetchFailed() }
        await failing.reload()
        XCTAssertEqual(failing.status, .failed)
        XCTAssertNil(failing.record)
        XCTAssertNil(failing.shareable)

        let empty = BodyRecordModel(day: at(12), calendar: calendar) { _ in [] }
        await empty.reload()
        XCTAssertEqual(empty.record?.isEmpty, true)
        XCTAssertNil(empty.shareable)
    }

    /// 読み直すと最新の値に変わる（ヘルスケアから戻ったとき）。
    func testReloadPicksUpNewReadings() async {
        var readings: [BodyReading] = []
        let model = BodyRecordModel(day: at(12), calendar: calendar) { _ in readings }
        await model.reload()
        XCTAssertNil(model.shareable)
        readings = [BodyReading(date: at(12), metric: .weight, value: 70.5)]
        await model.reload()
        XCTAssertEqual(model.shareable?.latest(.weight)?.value, 70.5)
    }

    /// 未来の日へは進まない。
    func testCannotMoveToFutureDay() async {
        let model = BodyRecordModel(day: at(12), calendar: calendar) { _ in [] }
        await model.move(by: 1, now: at(12, 20))
        XCTAssertEqual(model.day, calendar.startOfDay(for: at(12)))
        await model.move(by: -1, now: at(12, 20))
        XCTAssertEqual(model.day, calendar.startOfDay(for: at(11)))
    }
}
