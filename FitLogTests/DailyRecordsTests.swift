import XCTest
import SwiftData
@testable import FitLog

/// S25 日別記録ビューと起動時の中断復帰をテストする（SPEC.md §3 S25、§5）。
final class DailyRecordsTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: WorkoutStore!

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

    private func exercise(_ part: BodyPart) -> Exercise {
        let item = Exercise(catalogId: "X", name: part.displayName, category: part, tool: .machine,
                            partDetail: "", recordType: .weightReps, mets: 4)
        context.insert(item)
        return item
    }

    /// その日に実施した部位は、部位の定義順に重複なく並ぶ。完了セットのない種目（予定だけなど）は数えない。
    func testBodyPartsOnDay() throws {
        let day = Date()
        let session = try store.addExercises([exercise(.legs), exercise(.chest), exercise(.legs)], on: day)
        let items = try store.fetchExercises(sessionId: session.id)
        try store.fetchSets(of: items[0])[0].isCompleted = true     // 脚：完了
        try store.fetchSets(of: items[2])[0].isCompleted = true     // 脚：完了（重複）
        // 胸（items[1]）は完了セットなし
        let other = store.makeSession(on: day)
        let back = try store.addExercise(exercise(.back), to: other)
        try store.fetchSets(of: back)[0].isCompleted = true
        store.save()
        XCTAssertEqual(try store.bodyParts(on: day), [.back, .legs])
        XCTAssertEqual(try store.bodyParts(on: day.addingTimeInterval(-86_400)), [])
    }

    /// 予定だけの日にはドットを付けない。
    func testNoDotsForPlannedOnly() throws {
        let day = Date()
        try store.addExercises([exercise(.chest)], on: day)
        store.save()
        XCTAssertEqual(try store.bodyParts(on: day), [])
        XCTAssertEqual(try store.recordedSessions(on: day).count, 1)   // カードは「予定」として出す
    }

    /// カードの状態表示。
    func testStatusLabel() {
        XCTAssertEqual(DailyText.statusLabel(.planned), "予定")
        XCTAssertEqual(DailyText.statusLabel(.inProgress), "実施中")
        XCTAssertEqual(DailyText.statusLabel(.completed), "完了")
    }

    /// 実施中の記録があるあいだは、別の記録を開始しない（二重開始の防止）。
    func testStartBlockedWhileAnotherActive() throws {
        let first = try store.addExercises([exercise(.chest)], on: Date())
        XCTAssertEqual(store.startAndSave(first), .started)
        let other = store.makeSession(on: Date().addingTimeInterval(86_400))
        try store.addExercise(exercise(.back), to: other)
        XCTAssertEqual(store.startAndSave(other), .otherActive(first.id))
        XCTAssertEqual(other.status, .planned)
        XCTAssertNil(other.startedAt)
        XCTAssertEqual(store.startAndSave(first), .started)            // 同じ記録の再開始は妨げない
        store.finish(first)
        XCTAssertEqual(store.startAndSave(other), .started)
    }

    /// 種目のないセッションはカードに出さない。
    func testRecordedSessionsSkipsEmpty() throws {
        let day = Date()
        store.makeSession(on: day)
        let filled = try store.addExercises([exercise(.chest)], on: day)
        store.save()
        XCTAssertEqual(try store.recordedSessions(on: day).map(\.id), [filled.id])
    }

    /// 週ストリップは日曜始まりの5週（35日）で、指定日を含む。
    func testWeekStripDays() throws {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 3
        let day = Calendar.current.date(from: components)!
        let days = WeekStrip.days(around: day)
        XCTAssertEqual(days.count, 35)
        XCTAssertEqual(Calendar.current.component(.weekday, from: days[0]), 1)
        XCTAssertTrue(days.contains { Calendar.current.isDate($0, inSameDayAs: day) })
        XCTAssertEqual(WeekStrip.weekdayLabel(day), "木")
    }

    /// セットごとの推定1RM の表示。9kg×10回 → 1RM:11.25kg、8kg×10回 → 1RM:10kg。
    func testOneRMText() throws {
        XCTAssertEqual(DailyText.oneRM(WorkoutSet(workoutExerciseId: UUID(), order: 0, weightKg: 9, reps: 10)), "1RM:11.25kg")
        XCTAssertEqual(DailyText.oneRM(WorkoutSet(workoutExerciseId: UUID(), order: 0, weightKg: 8, reps: 10)), "1RM:10kg")
        XCTAssertEqual(DailyText.oneRM(WorkoutSet(workoutExerciseId: UUID(), order: 0, weightKg: 5.5, reps: 10)), "1RM:6.88kg")
    }

    private struct FetchFailure: Error {}

    /// 起動時: 取得に失敗したら .failed（再試行を促し、新しい記録へは進まない）。
    func testResumeDecisionOnFetchFailure() {
        let id = UUID()
        XCTAssertEqual(ResumeRule.decide(.success(id)), .open(.workout(sessionId: id)))
        XCTAssertEqual(ResumeRule.decide(.success(nil)), .none)
        XCTAssertEqual(ResumeRule.decide(.failure(FetchFailure())), .failed)
    }

    /// FAB: 「トレーニングを記録」は取得に失敗したら S04 へ進まない。ほかの項目は影響を受けない。
    func testFabDecisionOnFetchFailure() {
        let today = Date()
        XCTAssertEqual(FabMenuItem.recordTraining.decide(today: today, active: .failure(FetchFailure())), .failed)
        XCTAssertEqual(FabMenuItem.recordTraining.decide(today: today, active: .success(nil)), .open(.addTraining(day: today)))
        XCTAssertEqual(FabMenuItem.todayRecords.decide(today: today, active: .failure(FetchFailure())), .open(.dailyRecords(day: today)))
        XCTAssertEqual(FabMenuItem.recordBody.decide(today: today, active: .failure(FetchFailure())), .open(.bodyRecord))
    }

    /// 起動時: 実施中のセッションがあれば S09、なければ何も開かない。
    func testResumeRule() throws {
        XCTAssertNil(ResumeRule.route(activeSessionId: nil))
        let id = UUID()
        XCTAssertEqual(ResumeRule.route(activeSessionId: id), .workout(sessionId: id))
    }
}
