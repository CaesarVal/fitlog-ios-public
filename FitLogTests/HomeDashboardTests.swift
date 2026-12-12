import XCTest
import SwiftData
@testable import FitLog

/// ホーム（S01）の週間集計と部位ごとの休息リングをテストする（SPEC.md §3 S01・S21、§6）。
final class HomeDashboardTests: XCTestCase {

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
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self,
            GoalSettings.self, BodyPartRestSetting.self,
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

    /// 2026年の日付（東京時間の hour 時）。
    private func day(_ month: Int, _ day: Int, hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func exercise(_ part: BodyPart) -> Exercise {
        let item = Exercise(catalogId: "X", name: part.displayName, category: part, tool: .machine,
                            partDetail: "", recordType: .weightReps, mets: 4)
        context.insert(item)
        return item
    }

    /// 指定日に minutes 分のセッションを作る。status が completed なら終了まで済ませる。
    @discardableResult
    private func session(on date: Date, minutes: Int, status: SessionStatus = .completed) -> WorkoutSession {
        let session = store.makeSession(on: date)
        if status != .planned { store.start(session, at: date) }
        if status == .completed { store.finish(session, at: date.addingTimeInterval(Double(minutes) * 60)) }
        return session
    }

    /// その部位の種目を1つ入れ、completed なら1セット目を完了にする。
    private func train(_ part: BodyPart, on date: Date, completed: Bool = true) throws {
        let owner = session(on: date, minutes: 30)
        let item = try store.addExercise(exercise(part), to: owner)
        try store.fetchSets(of: item)[0].isCompleted = completed
    }

    // MARK: - 週間集計

    /// 日曜始まりの週に、完了したセッションの分数だけを曜日別に足す。実施中・予定・前週は数えない。
    func testWeeklySummaryCountsCompletedSessionsOfTheWeek() throws {
        session(on: day(11, 29), minutes: 30)                       // 日
        session(on: day(12, 1), minutes: 45)                        // 火
        session(on: day(12, 1, hour: 18), minutes: 20)              // 火（2回目）
        session(on: day(12, 2), minutes: 60, status: .inProgress)   // 水：実施中は数えない
        session(on: day(12, 3), minutes: 0, status: .planned)       // 木：予定は数えない
        session(on: day(11, 28), minutes: 90)                       // 前週の土
        session(on: day(12, 6), minutes: 90)                        // 翌週の日
        store.save()

        let summary = try store.weeklySummary(containing: day(12, 2), calendar: calendar)
        XCTAssertEqual(summary.minutesByDay, [30, 0, 65, 0, 0, 0, 0])
        XCTAssertEqual(summary.totalMinutes, 95)
        XCTAssertEqual(HomeText.weekRange(summary, calendar: calendar), "11/29〜12/5")
    }

    /// 目標が未設定なら「目標の--%」、設定済みなら合計分数 ÷ 目標。
    func testWeeklyPercentUsesGoalSettings() throws {
        session(on: day(12, 1), minutes: 90)
        store.save()
        var summary = try store.weeklySummary(containing: day(12, 2), calendar: calendar)
        XCTAssertNil(summary.targetMinutes)
        XCTAssertEqual(HomeText.percentLabel(summary), "目標の--%")

        context.insert(GoalSettings(weeklyTargetMinutes: 180))
        store.save()
        summary = try store.weeklySummary(containing: day(12, 2), calendar: calendar)
        XCTAssertEqual(summary.percent, 50)
        XCTAssertEqual(HomeText.percentLabel(summary), "目標の50%")
    }

    /// 記録がない週は 0 分（仮の値は出さない）。
    func testWeeklySummaryEmptyWeek() throws {
        let summary = try store.weeklySummary(containing: day(12, 2), calendar: calendar)
        XCTAssertEqual(summary.minutesByDay, Array(repeating: 0, count: 7))
        XCTAssertEqual(summary.totalMinutes, 0)
    }

    // MARK: - 休息リング

    /// 設定がなければ筋トレ7部位を初期の順で出し、最終実施日（完了セットのある日）から「今日／超過○日／記録なし」を出す。
    func testRestRingsDefaultSettings() throws {
        try train(.chest, on: day(12, 5))
        try train(.chest, on: day(12, 11))       // より新しい日を使う
        try train(.back, on: day(12, 12))        // 今日
        try train(.legs, on: day(12, 12), completed: false)   // 完了セットなしは数えない
        try train(.cardio, on: day(12, 12))      // 初期設定では非表示
        store.save()

        let rings = try store.restRings(today: day(12, 12, hour: 21), calendar: calendar)
        XCTAssertEqual(rings.map(\.part), [.chest, .back, .shoulder, .biceps, .triceps, .legs, .abs])
        let chest = rings[0], back = rings[1], legs = rings[5]
        XCTAssertEqual(chest.daysSince, 1)
        XCTAssertEqual(chest.label, "超過1日")
        XCTAssertEqual(chest.progress, 1)
        XCTAssertEqual(back.daysSince, 0)
        XCTAssertEqual(back.label, "今日")
        XCTAssertEqual(back.progress, 0)
        XCTAssertNil(legs.daysSince)
        XCTAssertEqual(legs.label, "記録なし")
        XCTAssertEqual(legs.progress, 0)
    }

    /// 保存済みの休息期間設定（S21）の表示順・表示/非表示・休息日数に従う。
    func testRestRingsFollowSavedSettings() throws {
        context.insert(BodyPartRestSetting(bodyPart: .chest, restDays: 1, isVisible: false, order: 0))
        context.insert(BodyPartRestSetting(bodyPart: .legs, restDays: 3, isVisible: true, order: 2))
        context.insert(BodyPartRestSetting(bodyPart: .cardio, restDays: 2, isVisible: true, order: 1))
        try train(.legs, on: day(12, 11))
        try train(.cardio, on: day(12, 2))
        store.save()

        let rings = try store.restRings(today: day(12, 12), calendar: calendar)
        XCTAssertEqual(rings.map(\.part), [.cardio, .legs])
        XCTAssertEqual(rings[0].daysSince, 10)
        XCTAssertEqual(rings[0].progress, 1)            // 上限は満了
        XCTAssertEqual(rings[1].daysSince, 1)
        XCTAssertEqual(rings[1].progress, 1.0 / 3.0, accuracy: 0.0001)
    }
}
