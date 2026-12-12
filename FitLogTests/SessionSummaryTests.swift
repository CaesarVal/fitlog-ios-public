import XCTest
import SwiftData
@testable import FitLog

/// 記録詳細（S13）の集計を SPEC.md §6 の検証式で確かめる。
final class SessionSummaryTests: XCTestCase {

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

    private func exercise(_ name: String, _ type: RecordType = .weightReps, _ part: BodyPart = .chest) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: part, tool: .machine,
                            partDetail: "", recordType: type, mets: 4)
        context.insert(item)
        return item
    }

    /// 完了済みのセットを並べる。最初の1セット（addExercise が作る空のセット）を上書きして使う。
    private func add(_ master: Exercise, to session: WorkoutSession,
                     _ sets: [(kg: Double, reps: Int)], incomplete: (kg: Double, reps: Int)? = nil) throws {
        let item = try store.addExercise(master, to: session)
        for (index, value) in sets.enumerated() {
            let set = try index == 0 ? store.sets(of: item)[0] : store.addSet(to: item)
            set.weightKg = value.kg
            set.reps = value.reps
            set.isCompleted = true
        }
        if let incomplete {
            let set = try store.addSet(to: item)
            set.weightKg = incomplete.kg
            set.reps = incomplete.reps
            set.isCompleted = false
        }
    }

    private func finishedSession(daysAgo: Double) -> WorkoutSession {
        let date = Date(timeIntervalSinceNow: -daysAgo * 86_400)
        let session = store.makeSession(on: date)
        store.start(session, at: date)
        store.finish(session, at: date.addingTimeInterval(3_600))
        return session
    }

    /// 全体ボリューム 1,040 + 874 + 1,200 = 3,114 kg、総消費カロリー 85 kcal（S13 の表示例）。
    /// 未完了のセットはボリュームに入らず、筋トレのカロリーは加算されない。
    func testSpecExampleTotals() throws {
        let press = exercise("ケーブルプレスダウン", .weightReps, .triceps)
        let curl = exercise("ダンベルカール", .weightReps, .biceps)
        let legPress = exercise("レッグプレス", .weightReps, .legs)
        let treadmill = exercise("トレッドミル", .timeKcal, .cardio)
        let session = finishedSession(daysAgo: 0)
        try add(press, to: session, Array(repeating: (26, 10), count: 4), incomplete: (26, 10))
        try add(curl, to: session, [(23, 10), (23, 10), (23, 9), (23, 9)])
        try add(legPress, to: session, Array(repeating: (30, 10), count: 4))
        let cardio = try store.addExercise(treadmill, to: session)
        let run = store.sets(of: cardio)[0]
        run.durationSec = 900
        run.kcal = 85
        run.isCompleted = true

        let summary = try store.summary(of: session)
        XCTAssertEqual(summary.exercises.map(\.volumeKg), [1_040, 874, 1_200, 0])
        XCTAssertEqual(summary.totalVolumeKg, 3_114)
        XCTAssertEqual(summary.totalKcal, 85)
    }

    /// 前回比 = 今回 − 前回。前回は、このセッションより前に終わった同じ種目のセッション。
    func testVolumeDiffAgainstPreviousSession() throws {
        let press = exercise("ケーブルプレスダウン")
        let older = finishedSession(daysAgo: 10)
        try add(press, to: older, [(20, 10)])
        let previous = finishedSession(daysAgo: 3)
        try add(press, to: previous, [(26, 10), (26, 10), (26, 10), (26, 8)])  // 988 kg
        let current = finishedSession(daysAgo: 0)
        try add(press, to: current, Array(repeating: (26, 10), count: 4))     // 1,040 kg

        let item = try store.summary(of: current).exercises[0]
        XCTAssertEqual(item.previousVolumeKg, 988)
        XCTAssertEqual(item.volumeDiffKg, 52)
        XCTAssertEqual(Calculations.formatVolumeDiff(item.volumeDiffKg!), "+52 kg")
    }

    /// 今回に同じ種目が2件あれば合算して比べ、前回比は最初の1件にだけ出す。
    /// 前回 100 kg、今回 60 + 50 kg → +10 kg を1回。
    func testDuplicateExerciseComparedOnce() throws {
        let press = exercise("ケーブルプレスダウン")
        let previous = finishedSession(daysAgo: 3)
        try add(press, to: previous, [(10, 10)])                 // 100 kg
        let current = finishedSession(daysAgo: 0)
        try add(press, to: current, [(6, 10)])                   // 60 kg
        try add(press, to: current, [(5, 10)])                   // 50 kg

        let items = try store.summary(of: current).exercises
        XCTAssertEqual(items.map(\.volumeKg), [60, 50])
        XCTAssertEqual(items[0].volumeDiffKg, 10)
        XCTAssertNil(items[1].volumeDiffKg)
    }

    /// 前回がなければ前回比は nil。終わっていないセッションや後のセッションは前回に数えない。
    func testNoPreviousWhenOnlyLaterOrUnfinished() throws {
        let press = exercise("ケーブルプレスダウン")
        let current = finishedSession(daysAgo: 5)
        try add(press, to: current, [(26, 10)])
        let later = finishedSession(daysAgo: 1)
        try add(press, to: later, [(30, 10)])
        let unfinished = store.makeSession(on: Date(timeIntervalSinceNow: -7 * 86_400))
        try add(press, to: unfinished, [(40, 10)])

        XCTAssertNil(try store.summary(of: current).exercises[0].volumeDiffKg)
        XCTAssertEqual(try store.summary(of: later).exercises[0].volumeDiffKg, 40)
    }

    /// 前回比の表示。
    func testFormatVolumeDiff() throws {
        XCTAssertEqual(Calculations.formatVolumeDiff(230), "+230 kg")
        XCTAssertEqual(Calculations.formatVolumeDiff(0), "±0 kg")
        XCTAssertEqual(Calculations.formatVolumeDiff(0.04), "±0 kg")
        XCTAssertEqual(Calculations.formatVolumeDiff(-12.5), "-12.5 kg")
    }
}

/// S13 の表示文字列とシェアの文面をテストする。
final class SessionTextTests: XCTestCase {

    /// 3桁区切り（例: 3,114 kg）。
    func testGrouped() throws {
        XCTAssertEqual(SessionText.grouped(3_114), "3,114")
        XCTAssertEqual(SessionText.grouped(85), "85")
        XCTAssertEqual(SessionText.grouped(52.5), "52.5")
    }

    /// 前回比の表示。合算したときは比べた合計を添える。
    func testDiffLabel() throws {
        XCTAssertEqual(SessionText.diffLabel(diff: 52, sessionVolumeKg: 1_040, volumeKg: 1_040), "+52 kg")
        XCTAssertEqual(SessionText.diffLabel(diff: 10, sessionVolumeKg: 110, volumeKg: 60), "+10 kg（同じ種目の合計 110 kg）")
        XCTAssertEqual(SessionText.diffLabel(diff: -1_200, sessionVolumeKg: 1_300, volumeKg: 600), "-1200 kg（同じ種目の合計 1,300 kg）")
    }

    /// セット明細のセル。有酸素は「00:15:00」「85 kcal」。
    func testCells() throws {
        let strength = WorkoutSet(workoutExerciseId: UUID(), order: 0, weightKg: 26, reps: 10)
        XCTAssertEqual(SessionText.cells(for: strength, number: 1, recordType: .weightReps), ["1", "26", "10"])
        let cardio = WorkoutSet(workoutExerciseId: UUID(), order: 0, durationSec: 900, kcal: 85)
        XCTAssertEqual(SessionText.cells(for: cardio, number: 2, recordType: .timeKcal), ["2", "00:15:00", "85 kcal"])
    }
}
