import XCTest
import SwiftData
@testable import FitLog

/// S14 カレンダー（タブ）をテストする（SPEC.md §3 S14）。
final class CalendarTests: XCTestCase {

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

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 18, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func exercise(_ name: String, _ part: BodyPart, _ type: RecordType = .weightReps) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: part, tool: .machine,
                            partDetail: "", recordType: type, mets: 4)
        context.insert(item)
        return item
    }

    /// セッションを1件作る。entries は（種目, セット[(重量, 回数, 完了)]）。
    @discardableResult
    private func session(at date: Date, minutes: Int = 60, status: SessionStatus = .completed,
                         _ entries: [(Exercise, [(Double, Int, Bool)])]) throws -> WorkoutSession {
        let session = store.makeSession(on: date)
        if status != .planned { store.start(session, at: date) }
        if status == .completed { store.finish(session, at: date.addingTimeInterval(TimeInterval(minutes * 60))) }
        for (master, sets) in entries {
            let item = try store.addExercise(master, to: session)
            let first = try store.fetchSets(of: item)[0]
            first.weightKg = sets[0].0; first.reps = sets[0].1; first.isCompleted = sets[0].2
            for (weight, reps, done) in sets.dropFirst() {
                let set = try store.addSet(to: item)
                set.weightKg = weight; set.reps = reps; set.isCompleted = done
            }
        }
        store.save()
        return session
    }

    // MARK: - 月の範囲・カレンダーのマス

    /// その月の記録だけ。前月末の夜・翌月1日の朝は入らない（月境界）。
    func testMonthBoundary() throws {
        let bench = exercise("ベンチプレス", .chest)
        try session(at: at(2026, 11, 30, 23, 30), [(bench, [(40, 10, true)])])
        try session(at: at(2026, 12, 1, 0, 10), [(bench, [(42, 10, true)])])
        try session(at: at(2026, 12, 31, 23, 50), [(bench, [(44, 10, true)])])
        try session(at: at(2027, 1, 1, 0, 5), [(bench, [(46, 10, true)])])

        let december = try store.calendarMonth(containing: at(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(december.days.map { calendar.component(.day, from: $0.day) }, [31, 1])   // 新しい順
        XCTAssertEqual(december.summary.days, 2)
        let january = try store.calendarMonth(containing: at(2027, 1, 20), calendar: calendar)
        XCTAssertEqual(january.days.count, 1)
    }

    /// 日曜始まりのマス。2026年12月は火曜始まり（先頭の空白2つ、31日）。2026年2月は日曜始まり。
    func testGridDaysAndMonthShift() {
        let december = CalendarText.gridDays(of: at(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(december.prefix(2).filter { $0 == nil }.count, 2)
        XCTAssertEqual(december.compactMap { $0 }.count, 31)
        XCTAssertEqual(calendar.component(.day, from: december[2]!), 1)
        let february = CalendarText.gridDays(of: at(2026, 2, 10), calendar: calendar)
        XCTAssertNotNil(february.first ?? nil)
        XCTAssertEqual(february.count, 28)

        let next = CalendarText.shift(at(2026, 12, 15), by: 1, calendar: calendar)
        XCTAssertEqual(CalendarText.monthTitle(next, calendar: calendar), "2027年1月")
        let previous = CalendarText.shift(at(2026, 1, 31), by: -1, calendar: calendar)
        XCTAssertEqual(CalendarText.monthTitle(previous, calendar: calendar), "2025年12月")
    }

    // MARK: - 同日複数記録・対象

    /// 同じ日の2回のトレーニングは1日にまとめ、時刻順に並べる。月サマリーは日数1・種目行の数・時間の合計。
    func testSameDayMultipleSessions() throws {
        let bench = exercise("ベンチプレス", .chest), squat = exercise("スクワット", .legs)
        let row = exercise("ロウ", .back)
        try session(at: at(2026, 12, 3, 18), minutes: 40, [(squat, [(80, 5, true)])])
        try session(at: at(2026, 12, 3, 9), minutes: 60, [(bench, [(26, 10, true)]), (row, [(40, 10, true)])])

        let month = try store.calendarMonth(containing: at(2026, 12, 3), calendar: calendar)
        XCTAssertEqual(month.days.count, 1)
        let day = month.days[0]
        XCTAssertEqual(day.sessions.map { CalendarText.time($0.time, calendar: calendar) }, ["09:00", "18:00"])
        XCTAssertEqual(day.bodyParts, [.chest, .back, .legs])
        XCTAssertEqual(month.summary, CalendarSummary(days: 1, exercises: 3, minutes: 100))
        XCTAssertEqual(CalendarText.duration(minutes: month.summary.minutes), "1 h 40 m")
        XCTAssertEqual(CalendarText.dayHeading(day.day, calendar: calendar), "2026年 12月 3日（木）")
    }

    /// 予定・実施中のトレーニングと、完了セットのない種目は数えない。
    func testOnlyCompletedWork() throws {
        let bench = exercise("ベンチプレス", .chest), curl = exercise("カール", .biceps)
        try session(at: at(2026, 12, 5), status: .planned, [(bench, [(40, 10, false)])])
        try session(at: at(2026, 12, 6), status: .inProgress, [(bench, [(40, 10, true)])])
        try session(at: at(2026, 12, 7), minutes: 30, [(bench, [(40, 10, true)]), (curl, [(10, 10, false)])])
        try session(at: at(2026, 12, 8), minutes: 30, [(curl, [(10, 10, false)])])

        let month = try store.calendarMonth(containing: at(2026, 12, 1), calendar: calendar)
        XCTAssertEqual(month.days.map { calendar.component(.day, from: $0.day) }, [7])
        XCTAssertEqual(month.days[0].sessions[0].rows.map { $0.exercise?.name }, ["ベンチプレス"])
        XCTAssertEqual(month.summary, CalendarSummary(days: 1, exercises: 1, minutes: 30))
    }

    // MARK: - 部位フィルタ

    /// 部位を選ぶと、ドット・記録リスト・月サマリーをすべてその部位の分にする（実施時間はその部位を含むトレーニング）。
    func testPartFilterNarrowsEverything() throws {
        let bench = exercise("ベンチプレス", .chest), fly = exercise("フライ", .chest)
        let squat = exercise("スクワット", .legs)
        try session(at: at(2026, 12, 3, 9), minutes: 60, [(bench, [(26, 10, true)]), (squat, [(80, 5, true)])])
        try session(at: at(2026, 12, 3, 18), minutes: 20, [(squat, [(80, 5, true)])])
        try session(at: at(2026, 12, 10), minutes: 45, [(fly, [(12, 12, true)])])
        try session(at: at(2026, 12, 12), minutes: 50, [(squat, [(90, 5, true)])])

        let all = try store.calendarMonth(containing: at(2026, 12, 1), calendar: calendar)
        XCTAssertEqual(all.summary, CalendarSummary(days: 3, exercises: 5, minutes: 175))

        let chest = try store.calendarMonth(containing: at(2026, 12, 1), part: .chest, calendar: calendar)
        XCTAssertEqual(chest.days.map { calendar.component(.day, from: $0.day) }, [10, 3])
        XCTAssertEqual(chest.summary, CalendarSummary(days: 2, exercises: 2, minutes: 105))
        XCTAssertTrue(chest.days.flatMap(\.sessions).flatMap(\.rows).allSatisfy { $0.part == .chest })
        XCTAssertEqual(chest.bodyPartsByDay[calendar.startOfDay(for: at(2026, 12, 3))], [.chest])
        XCTAssertNil(chest.bodyPartsByDay[calendar.startOfDay(for: at(2026, 12, 12))])

        let cardio = try store.calendarMonth(containing: at(2026, 12, 1), part: .cardio, calendar: calendar)
        XCTAssertTrue(cardio.days.isEmpty)
        XCTAssertEqual(cardio.summary, CalendarSummary(days: 0, exercises: 0, minutes: 0))
    }

    // MARK: - 要約・表示

    /// 筋トレの要約：代表は最も重いセット（同じ重量なら回数が多い方）、セット数、総ボリューム（完了セット）。
    func testStrengthRowSummary() throws {
        let bench = exercise("ベンチプレス", .chest)
        try session(at: at(2026, 12, 3), [(bench, [(26, 10, true), (26, 10, true), (26, 10, true), (26, 10, true)])])
        let press = exercise("ショルダープレス", .shoulder)
        try session(at: at(2026, 12, 4), [(press, [(20, 10, true), (30, 6, true), (30, 8, true), (40, 5, false)])])

        let month = try store.calendarMonth(containing: at(2026, 12, 1), calendar: calendar)
        let rows = month.days.flatMap(\.sessions).flatMap(\.rows)
        XCTAssertEqual(rows.first { $0.exercise?.name == "ベンチプレス" }?.summary, "26kg x 10 4 1040kg")
        XCTAssertEqual(rows.first { $0.exercise?.name == "ショルダープレス" }?.summary, "30kg x 8 3 620kg")
    }

    /// 有酸素は 合計時間 セット数 合計kcal。時間のみ・回数のみの形も。
    func testOtherRowSummaries() {
        let id = UUID()
        let bike = [WorkoutSet(workoutExerciseId: id, order: 0, durationSec: 900, kcal: 100, isCompleted: true),
                    WorkoutSet(workoutExerciseId: id, order: 1, durationSec: 900, kcal: 110, isCompleted: true)]
        XCTAssertEqual(CalendarText.rowSummary(sets: bike, recordType: .timeKcal), "00:30:00 2セット 210kcal")
        XCTAssertEqual(CalendarText.rowSummary(sets: bike, recordType: .timeOnly), "00:30:00 2セット")
        let pushups = [WorkoutSet(workoutExerciseId: id, order: 0, reps: 20, isCompleted: true),
                       WorkoutSet(workoutExerciseId: id, order: 1, reps: 15, isCompleted: true)]
        XCTAssertEqual(CalendarText.rowSummary(sets: pushups, recordType: .repsOnly), "20回 2セット")
        XCTAssertEqual(CalendarText.rowSummary(sets: [], recordType: .weightReps), "")
        XCTAssertEqual(CalendarText.duration(minutes: 160), "2 h 40 m")
        XCTAssertEqual(CalendarText.duration(minutes: 40), "40 m")
        XCTAssertEqual(CalendarText.duration(minutes: 0), "0 m")
    }

    // MARK: - レビュー対応（bdc42c6）

    /// 部位ドットは1行に最大5つで折り返し、全10部位でも2行。1行の幅は最も狭いマスに収まり、並び順は変えない。
    func testDotLayoutFitsNarrowCell() {
        let all = BodyPart.allCases
        let rows = CalendarDotLayout.rows(all)
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.count <= CalendarDotLayout.perRow })
        XCTAssertEqual(rows.flatMap { $0 }, all)
        let widest = rows.map { CalendarDotLayout.rowWidth(count: $0.count) }.max() ?? 0
        XCTAssertLessThanOrEqual(widest, CalendarDotLayout.narrowestCellWidth)
        XCTAssertLessThan(widest, 68)   // 以前の1行並び（10部位で約68pt）より狭い
        XCTAssertEqual(CalendarDotLayout.areaHeight, CalendarDotLayout.height(rows: 2))
        XCTAssertLessThanOrEqual(CalendarDotLayout.areaHeight, 12)   // マス（48pt）の日付の下に収まる

        XCTAssertTrue(CalendarDotLayout.rows([]).isEmpty)
        XCTAssertEqual(CalendarDotLayout.rows(Array(all.prefix(6))).map(\.count), [5, 1])
        XCTAssertEqual(CalendarDotLayout.rows([.chest, .legs]), [[.chest, .legs]])
        XCTAssertEqual(CalendarDotLayout.rowWidth(count: 0), 0)
        XCTAssertEqual(CalendarDotLayout.rowWidth(count: 1), CalendarDotLayout.dotSize)
    }

    /// 前面のまま日付が変わったら、今日だけを更新する。見ている月（過去の月）と部位フィルタはそのまま。
    func testDayChangeKeepsMonthAndFilter() {
        var state = CalendarViewState(now: at(2026, 12, 31, 23, 59), calendar: calendar)
        XCTAssertTrue(state.isToday(at(2026, 12, 31, 8), calendar: calendar))
        state.month = state.month.shifted(by: -2)   // 10月を見ている
        state.part = .chest

        XCTAssertFalse(state.refreshToday(now: at(2026, 12, 31, 23, 59), calendar: calendar))
        XCTAssertTrue(state.refreshToday(now: at(2027, 1, 1, 0, 1), calendar: calendar))
        XCTAssertEqual(state.month.title, "2026年10月")
        XCTAssertEqual(state.part, .chest)
        XCTAssertTrue(state.isToday(at(2027, 1, 1, 12), calendar: calendar))
        XCTAssertFalse(state.isToday(at(2026, 12, 31, 12), calendar: calendar))
    }

    // MARK: - レビュー対応（bb6b7ff）タイムゾーンの変更

    private func calendar(_ identifier: String) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: identifier)!
        return cal
    }

    private func date(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    /// 東京で12月を見ていて、ロサンゼルスへ移っても12月のまま。月の範囲・マス・記録はロサンゼルスの12月で作り直す。
    func testTimeZoneChangeTokyoToLosAngeles() throws {
        let tokyo = calendar("Asia/Tokyo"), la = calendar("America/Los_Angeles")
        var state = CalendarViewState(now: date(tokyo, 2026, 12, 1, 0), calendar: tokyo)   // 東京の12月1日0時
        state.part = .chest
        XCTAssertEqual(state.month.title, "2026年12月")
        XCTAssertEqual(YearMonth(state.month.start(in: tokyo), calendar: la).title, "2026年11月")   // 以前の持ち方ではずれていた

        // ロサンゼルスで同じ瞬間は11月30日。今日は更新するが、見ている年月とフィルタは12月・胸のまま
        XCTAssertTrue(state.refreshToday(now: date(tokyo, 2026, 12, 1, 0), calendar: la))
        XCTAssertEqual(state.month.title, "2026年12月")
        XCTAssertEqual(state.part, .chest)
        XCTAssertTrue(state.isToday(date(la, 2026, 11, 30), calendar: la))

        let start = state.monthStart(in: la)
        XCTAssertEqual(la.dateComponents([.year, .month, .day, .hour], from: start),
                       DateComponents(year: 2026, month: 12, day: 1, hour: 0))
        XCTAssertEqual(CalendarText.gridDays(of: start, calendar: la).compactMap { $0 }.count, 31)

        // ロサンゼルスの12月1日朝の記録は12月に入り、11月30日夜の記録は入らない
        let bench = exercise("ベンチプレス", .chest)
        try session(at: date(la, 2026, 12, 1, 8), [(bench, [(40, 10, true)])])
        try session(at: date(la, 2026, 11, 30, 20), [(bench, [(40, 10, true)])])
        let month = try store.calendarMonth(containing: start, part: state.part, calendar: la)
        XCTAssertEqual(month.days.map { la.component(.day, from: $0.day) }, [1])
        XCTAssertEqual(month.summary.days, 1)
    }

    /// 逆方向（ロサンゼルス→東京）でも見ている年月はずれない。
    func testTimeZoneChangeLosAngelesToTokyo() {
        let tokyo = calendar("Asia/Tokyo"), la = calendar("America/Los_Angeles")
        var state = CalendarViewState(now: date(la, 2026, 11, 30, 23), calendar: la)   // LA の11月30日23時（東京では12月1日）
        state.month = state.month.shifted(by: -1)                                    // 10月を見ている
        state.part = .legs
        XCTAssertTrue(state.refreshToday(now: date(la, 2026, 11, 30, 23), calendar: tokyo))
        XCTAssertEqual(state.month.title, "2026年10月")
        XCTAssertEqual(state.part, .legs)
        XCTAssertTrue(state.isToday(date(tokyo, 2026, 12, 1), calendar: tokyo))
        XCTAssertEqual(tokyo.dateComponents([.month, .day, .hour], from: state.monthStart(in: tokyo)),
                       DateComponents(month: 10, day: 1, hour: 0))
    }

    /// 年またぎ：1月を見ていてタイムゾーンが変わっても1月のまま。前後の月への移動も年をまたぐ。
    func testTimeZoneChangeAcrossYear() {
        let tokyo = calendar("Asia/Tokyo"), la = calendar("America/Los_Angeles")
        var state = CalendarViewState(now: date(tokyo, 2027, 1, 1, 0), calendar: tokyo)   // 東京の2027年1月1日0時（LA は2026年12月31日）
        XCTAssertEqual(state.month.title, "2027年1月")
        state.refreshToday(now: date(tokyo, 2027, 1, 1, 0), calendar: la)
        XCTAssertEqual(state.month.title, "2027年1月")
        XCTAssertEqual(la.dateComponents([.year, .month, .day], from: state.monthStart(in: la)),
                       DateComponents(year: 2027, month: 1, day: 1))
        XCTAssertTrue(state.isToday(date(la, 2026, 12, 31), calendar: la))
        XCTAssertEqual(state.month.shifted(by: -1).title, "2026年12月")
        XCTAssertEqual(state.month.shifted(by: 12).title, "2028年1月")
        XCTAssertEqual(YearMonth(year: 2026, month: 0).title, "2025年12月")
        XCTAssertEqual(YearMonth(year: 2026, month: 13).title, "2027年1月")
    }
}

