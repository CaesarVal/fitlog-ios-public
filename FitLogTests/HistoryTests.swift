import XCTest
import SwiftData
@testable import FitLog

/// S05 履歴から読み込む・S12 最近の記録・S08 前回メモをテストする（SPEC.md §3 S05・S08・S12）。
final class HistoryTests: XCTestCase {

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

    private func day(_ d: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))!
    }

    private func exercise(_ name: String, _ part: BodyPart, _ type: RecordType = .weightReps) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: part, tool: .machine,
                            partDetail: "", recordType: type, mets: 4)
        context.insert(item)
        return item
    }

    /// 完了したセッションを1件作る。sets は（重量, 回数）の並び。
    @discardableResult
    private func completed(on date: Date, _ entries: [(Exercise, [(Double, Int)], String)], status: SessionStatus = .completed) throws -> WorkoutSession {
        let session = store.makeSession(on: date)
        if status != .planned { store.start(session, at: date) }
        if status == .completed { store.finish(session, at: date.addingTimeInterval(1800)) }
        for (master, sets, memo) in entries {
            let item = try store.addExercise(master, to: session)
            item.memo = memo
            let first = try store.fetchSets(of: item)[0]
            first.weightKg = sets[0].0; first.reps = sets[0].1; first.isCompleted = true
            for (weight, reps) in sets.dropFirst() {
                let set = try store.addSet(to: item)
                set.weightKg = weight; set.reps = reps; set.isCompleted = true
            }
        }
        store.save()
        return session
    }

    // MARK: - S05

    /// 完了したセッションだけを新しい順に出す。予定・実施中・種目のないセッションは出さない。部位タグは定義順。
    func testHistorySessionsListsCompletedNewestFirst() throws {
        let bench = exercise("ベンチプレス", .chest), squat = exercise("スクワット", .legs)
        try completed(on: day(5), [(bench, [(50, 10)], "")])
        let newer = try completed(on: day(9), [(squat, [(80, 5)], ""), (bench, [(55, 8)], "")])
        try completed(on: day(10), [(bench, [(60, 5)], "")], status: .inProgress)
        try completed(on: day(11), [(bench, [(60, 5)], "")], status: .planned)
        store.makeSession(on: day(8)); store.save()   // 種目なし

        let list = try store.historySessions()
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.first?.id, newer.id)
        XCTAssertEqual(list.first?.bodyParts, [.chest, .legs])
        XCTAssertEqual(list.first?.items.map { $0.exercise?.name }, ["スクワット", "ベンチプレス"])
    }

    /// 読み込むと、今日の予定へ重量・回数ごとコピーされる。完了は外れ、メモはコピーしない。元の記録は変わらない。
    func testCopyHistoryCopiesWeightAndReps() throws {
        let bench = exercise("ベンチプレス", .chest)
        let source = try completed(on: day(9), [(bench, [(55, 8), (60, 6)], "肩に注意")])
        let picked = try store.historySessions().flatMap(\.items)

        let session = try XCTUnwrap(store.copyHistoryAndSave(picked, on: day(12), calendar: calendar))
        XCTAssertEqual(session.status, .planned)
        XCTAssertNotEqual(session.id, source.id)
        let items = try store.fetchExercises(sessionId: session.id)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].exerciseId, bench.id)
        XCTAssertEqual(items[0].memo, "")
        let sets = try store.fetchSets(of: items[0])
        XCTAssertEqual(sets.map(\.weightKg), [55, 60])
        XCTAssertEqual(sets.map(\.reps), [8, 6])
        XCTAssertFalse(sets.contains(where: \.isCompleted))
        // 元の記録はそのまま
        let original = try store.fetchExercises(sessionId: source.id)
        XCTAssertEqual(try store.fetchSets(of: original[0]).filter(\.isCompleted).count, 2)
    }

    /// その日の予定がすでにあれば、そこへ末尾に追加する（新しいセッションは作らない）。
    func testCopyHistoryAppendsToExistingPlan() throws {
        let bench = exercise("ベンチプレス", .chest), row = exercise("ロウ", .back)
        try completed(on: day(9), [(bench, [(55, 8)], "")])
        let plan = try store.addExercises([row], on: day(12), calendar: calendar)
        store.save()
        let picked = try store.historySessions().flatMap(\.items)
        let session = try XCTUnwrap(store.copyHistoryAndSave(picked, on: day(12), calendar: calendar))
        XCTAssertEqual(session.id, plan.id)
        XCTAssertEqual(try store.fetchExercises(sessionId: plan.id).map(\.order), [0, 1])
    }

    /// 保存に失敗したら、この操作だけ取り消して nil。
    func testCopyHistorySaveFailure() throws {
        let bench = exercise("ベンチプレス", .chest)
        try completed(on: day(9), [(bench, [(55, 8)], "")])
        let picked = try store.historySessions().flatMap(\.items)
        var failing = store!
        var calls = 0
        failing.saveHandler = {
            calls += 1
            if calls == 2 { throw CocoaError(.fileWriteUnknown) }
            try self.context.save()
        }
        XCTAssertNil(failing.copyHistoryAndSave(picked, on: day(12), calendar: calendar))
        XCTAssertNil(try store.plannedSession(on: day(12), calendar: calendar))
    }

    // MARK: - S12 / S08

    /// 最近の記録はその種目の完了した記録を新しい順に。今のセッションは除く。読み込むと今のセットを置き換える（完了は外す）。
    func testRecentRecordsAndLoad() throws {
        let bench = exercise("ベンチプレス", .chest)
        try completed(on: day(5), [(bench, [(50, 10)], "")])
        try completed(on: day(9), [(bench, [(55, 8), (57.5, 6)], "")])
        let today = try store.addExercises([bench], on: day(12), calendar: calendar)
        let current = try store.fetchExercises(sessionId: today.id)[0]
        store.save()

        let records = try store.recentRecords(exerciseId: bench.id, excluding: today.id)
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[0].entry.volumeKg, 55 * 8 + 57.5 * 6)
        XCTAssertEqual(HistoryText.dateTime(records[0].session.startedAt!, calendar: calendar), "2026.12.09 18:00")
        XCTAssertEqual(HistoryText.daysAgo(records[0].session.startedAt!, now: day(12), calendar: calendar), "3日前")

        XCTAssertTrue(store.loadRecentAndSave(records[0], into: current))
        let sets = try store.fetchSets(of: current)
        XCTAssertEqual(sets.map(\.weightKg), [55, 57.5])
        XCTAssertEqual(sets.map(\.order), [0, 1])
        XCTAssertFalse(sets.contains(where: \.isCompleted))
    }

    /// 前回メモは、メモのある最新の過去記録から。日付は「26.12.09（水）」の形。
    func testPreviousMemo() throws {
        let bench = exercise("ベンチプレス", .chest)
        try completed(on: day(2), [(bench, [(50, 10)], "高さ19")])
        try completed(on: day(9), [(bench, [(55, 8)], "  ")])          // 空白だけは飛ばす
        let today = try store.addExercises([bench], on: day(12), calendar: calendar)
        store.save()
        let memo = try XCTUnwrap(store.previousMemo(exerciseId: bench.id, excluding: today.id))
        XCTAssertEqual(memo.memo, "高さ19")
        XCTAssertEqual(HistoryText.memoDate(memo.date, calendar: calendar), "26.12.02（水）")
    }

    /// 予定に入れただけで完了セットのない種目は、セッションが完了していても「最近の記録」「前回メモ」に使わない。
    func testRecentRecordsSkipUnperformedExercise() throws {
        let bench = exercise("ベンチプレス", .chest), row = exercise("ロウ", .back)
        try completed(on: day(5), [(bench, [(50, 10)], "前のメモ")])
        let skipped = try completed(on: day(9), [(row, [(40, 10)], "")])
        let unperformed = try store.addExercise(bench, to: skipped)   // 完了セットなし
        unperformed.memo = "やらなかった"
        store.save()
        let today = try store.addExercises([bench], on: day(12), calendar: calendar)
        store.save()
        let records = try store.recentRecords(exerciseId: bench.id, excluding: today.id)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].entry.item.memo, "前のメモ")
        XCTAssertEqual(try store.previousMemo(exerciseId: bench.id, excluding: today.id)?.memo, "前のメモ")
    }

    /// S05 は件数を区切って読める（「さらに表示」で増やす）。
    func testHistorySessionsLimit() throws {
        let bench = exercise("ベンチプレス", .chest)
        for d in 1...3 { try completed(on: day(d), [(bench, [(50, 10)], "")]) }
        XCTAssertEqual(try store.historySessions(limit: 2).count, 2)
        XCTAssertEqual(try store.historySessions(limit: 10).count, 3)
    }

    /// 置き換え前の確認：空のセット1つだけなら確認しない。入力済み（未完了でも）やセットを増やしていれば確認する。
    func testIsUntouched() {
        let id = UUID()
        XCTAssertTrue(WorkoutStore.isUntouched([WorkoutSet(workoutExerciseId: id, order: 0)]))
        XCTAssertFalse(WorkoutStore.isUntouched([WorkoutSet(workoutExerciseId: id, order: 0, weightKg: 40)]))
        XCTAssertFalse(WorkoutStore.isUntouched([WorkoutSet(workoutExerciseId: id, order: 0),
                                                 WorkoutSet(workoutExerciseId: id, order: 1)]))
    }

    /// セット明細の書式。
    func testSetLine() {
        let set = WorkoutSet(workoutExerciseId: UUID(), order: 0, weightKg: 55, reps: 8, durationSec: 600, kcal: 70)
        XCTAssertEqual(HistoryText.setLine(set, recordType: .weightReps), "55kg 8回")
        XCTAssertEqual(HistoryText.setLine(set, recordType: .timeKcal), "00:10:00 70 kcal")
    }
}
