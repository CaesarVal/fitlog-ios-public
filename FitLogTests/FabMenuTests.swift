import XCTest
@testable import FitLog

/// ホーム FAB（S02）の行き先をテストする（SPEC.md §2、§3 S25、§5 中断復帰）。
final class FabMenuTests: XCTestCase {

    private let today = Date(timeIntervalSince1970: 1_797_000_000)

    /// 項目は上から「本日の記録を見る／トレーニングを記録／カラダを記録」。
    func testItemOrderAndTitles() {
        XCTAssertEqual(FabMenuItem.allCases.map(\.title), ["本日の記録を見る", "トレーニングを記録", "カラダを記録"])
    }

    /// 本日の記録を見る → S25（今日）。
    func testTodayRecordsGoesToDailyRecords() {
        XCTAssertEqual(FabMenuItem.todayRecords.route(today: today, activeSessionId: nil), .dailyRecords(day: today))
    }

    /// トレーニングを記録 → 実施中のセッションがなければ S04（今日）。
    func testRecordTrainingWithoutActiveSessionGoesToHub() {
        XCTAssertEqual(FabMenuItem.recordTraining.route(today: today, activeSessionId: nil), .addTraining(day: today))
    }

    /// トレーニングを記録 → 実施中のセッションがあれば S09 の続き。
    func testRecordTrainingResumesActiveSession() {
        let id = UUID()
        XCTAssertEqual(FabMenuItem.recordTraining.route(today: today, activeSessionId: id), .workout(sessionId: id))
    }

    /// カラダを記録 → S03。実施中のセッションの有無に関係しない。
    func testRecordBodyGoesToBodyRecord() {
        XCTAssertEqual(FabMenuItem.recordBody.route(today: today, activeSessionId: UUID()), .bodyRecord)
    }

    /// 見出しは「○月○日 トレーニング」の形。
    func testDayTitle() {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 3
        let day = Calendar(identifier: .gregorian).date(from: components)!
        XCTAssertEqual(AppRoute.dayTitle(day, suffix: " トレーニング"), "12月3日 トレーニング")
    }
}
