import XCTest
import SwiftData
@testable import FitLog

/// S03 カラダ記録の代表値・共有文・フェーズ保存をテストする（SPEC.md §3 S03）。
final class BodyRecordTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: WorkoutStore!
    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return cal
    }()

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: DayPhase.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        store = WorkoutStore(context: context)
    }

    override func tearDownWithError() throws {
        store = nil
        context = nil
        container = nil
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// 1日に複数回測った日は、項目ごとに最新のサンプルを代表値にする。別の日のサンプルは入れない。
    func testLatestSamplePerMetric() {
        let readings = [
            BodyReading(date: at(12, 21), metric: .weight, value: 72.0),
            BodyReading(date: at(12, 7, 5), metric: .weight, value: 72.6),
            BodyReading(date: at(12, 7, 5), metric: .bodyFat, value: 18.5),
            BodyReading(date: at(11, 23), metric: .leanBodyMass, value: 58.0),   // 前日
        ]
        let record = BodyDay(day: at(12, 12), readings: readings, calendar: calendar)
        XCTAssertEqual(record.readings.count, 3)
        XCTAssertEqual(record.readings.first?.date, at(12, 7, 5))            // 時刻順
        XCTAssertEqual(record.latest(.weight)?.value, 72.0)
        XCTAssertEqual(record.latest(.bodyFat)?.value, 18.5)
        XCTAssertNil(record.latest(.leanBodyMass))                            // 画面では「データなし」
        XCTAssertEqual(BodyText.time(at(12, 7, 5), calendar: calendar), "7:05")
    }

    /// 同じ時刻・同じ値のサンプルが2件あっても、一覧の ID は重ならない（ヘルスケアのサンプル UUID を使う）。
    func testDuplicateReadingsKeepDistinctIds() {
        let a = BodyReading(id: UUID(), date: at(12, 7), metric: .weight, value: 72)
        let b = BodyReading(id: UUID(), date: at(12, 7), metric: .weight, value: 72)
        let record = BodyDay(day: at(12, 12), readings: [a, b], calendar: calendar)
        XCTAssertEqual(Set(record.readings.map(\.id)).count, 2)
    }

    /// データがない日は空状態。
    func testEmptyDay() {
        XCTAssertTrue(BodyDay(day: at(12, 12), readings: [], calendar: calendar).isEmpty)
    }

    /// 共有文には代表値と、選んでいればフェーズを入れる。ない項目は「データなし」。
    func testShareText() {
        let record = BodyDay(day: at(12, 12), readings: [
            BodyReading(date: at(12, 7), metric: .weight, value: 72.35),
        ], calendar: calendar)
        let text = BodyText.shareText(record, phase: .bulkup, calendar: calendar)
        XCTAssertEqual(text, """
        12月12日 カラダ記録
        体重 72.3 kg
        体脂肪率 データなし
        筋肉量（除脂肪体重） データなし
        フェーズ バルクアップ
        """.replacingOccurrences(of: "72.3 kg", with: String(format: "%.1f kg", 72.35)))
        XCTAssertFalse(BodyText.shareText(record, phase: nil, calendar: calendar).contains("フェーズ"))
    }

    /// フェーズは日付ごとに1件。選び直すと上書き、nil で解除。ほかの日には影響しない。
    func testPhaseIsSavedPerDay() throws {
        XCTAssertNil(try store.phase(on: at(12, 9), calendar: calendar))
        XCTAssertTrue(store.setPhaseAndSave(.diet, on: at(12, 9), calendar: calendar))
        XCTAssertTrue(store.setPhaseAndSave(.bulkup, on: at(12, 9, 30), calendar: calendar))
        XCTAssertTrue(store.setPhaseAndSave(.diet, on: at(11, 9), calendar: calendar))
        XCTAssertEqual(try store.phase(on: at(12, 20), calendar: calendar), .bulkup)
        XCTAssertEqual(try context.fetch(FetchDescriptor<DayPhase>()).count, 2)

        XCTAssertTrue(store.setPhaseAndSave(nil, on: at(12, 9), calendar: calendar))
        XCTAssertNil(try store.phase(on: at(12, 9), calendar: calendar))
        XCTAssertEqual(try store.phase(on: at(11, 9), calendar: calendar), .diet)
    }

    /// 保存に失敗したら、その操作だけを取り消して false。
    func testPhaseSaveFailureIsRolledBack() throws {
        XCTAssertTrue(store.setPhaseAndSave(.diet, on: at(12, 9), calendar: calendar))
        var failing = store!
        var calls = 0
        failing.saveHandler = {
            calls += 1
            if calls == 2 { throw CocoaError(.fileWriteUnknown) }   // 1回目（それまでの入力）は成功、操作の保存で失敗
            try self.context.save()
        }
        XCTAssertFalse(failing.setPhaseAndSave(.bulkup, on: at(12, 9), calendar: calendar))
        XCTAssertEqual(try store.phase(on: at(12, 9), calendar: calendar), .diet)
    }
}
