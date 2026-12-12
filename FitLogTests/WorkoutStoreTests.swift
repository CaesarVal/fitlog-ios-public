import XCTest
import SwiftData
@testable import FitLog

/// SPEC.md §5「データ一貫性ルール」（削除の連鎖・中断復帰）をテストする。
final class WorkoutStoreTests: XCTestCase {

    private var container: ModelContainer!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self,
            Routine.self, RoutineExercise.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private func makeExercise(_ context: ModelContext, rest: Int = 90) -> Exercise {
        let exercise = Exercise(
            catalogId: "E001", name: "ベンチプレス", category: .chest, tool: .barbell,
            partDetail: "大胸筋", recordType: .weightReps, mets: 6.0, defaultRestSec: rest
        )
        context.insert(exercise)
        return exercise
    }

    private func count<T: PersistentModel>(_ type: T.Type, _ context: ModelContext) -> Int {
        (try? context.fetchCount(FetchDescriptor<T>())) ?? -1
    }

    /// 種目の追加: 休憩時間は種目マスタのデフォルト、空のセットが1つ付く。並び順は末尾。
    func testAddExerciseUsesDefaultsAndAppends() throws {
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let exercise = makeExercise(context, rest: 120)
        let session = store.makeSession()
        let first = try store.addExercise(exercise, to: session)
        let second = try store.addExercise(exercise, to: session)
        XCTAssertEqual(first.restSec, 120)
        XCTAssertEqual(store.sets(of: first).count, 1)
        XCTAssertEqual(store.exercises(in: session).map(\.id), [first.id, second.id])
        XCTAssertEqual(session.status, .planned)
    }

    /// セットの追加は直前の値を引き継ぎ、完了は外す。最後の1セットは削除しない。
    func testAddAndRemoveSets() throws {
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let session = store.makeSession()
        let item = try store.addExercise(makeExercise(context), to: session)
        let firstSet = store.sets(of: item)[0]
        firstSet.weightKg = 55
        firstSet.reps = 8
        firstSet.isCompleted = true
        let added = try store.addSet(to: item)
        XCTAssertEqual(added.weightKg, 55)
        XCTAssertEqual(added.reps, 8)
        XCTAssertFalse(added.isCompleted)
        XCTAssertEqual(added.order, 1)
        try store.removeLastSet(from: item)
        store.save()
        XCTAssertEqual(store.sets(of: item).count, 1)
        try store.removeLastSet(from: item)
        store.save()
        XCTAssertEqual(store.sets(of: item).count, 1)
    }

    /// セッション削除 → 配下の種目とセットも削除される。
    func testDeleteSessionCascades() throws {
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let exercise = makeExercise(context)
        let session = store.makeSession()
        let item = try store.addExercise(exercise, to: session)
        try store.addSet(to: item)
        try store.addExercise(exercise, to: session)
        let other = store.makeSession()
        try store.addExercise(exercise, to: other)
        store.save()
        XCTAssertEqual(count(WorkoutSet.self, context), 4)

        try store.deleteSession(session)
        store.save()
        XCTAssertEqual(count(WorkoutSession.self, context), 1)
        XCTAssertEqual(count(WorkoutExercise.self, context), 1)
        XCTAssertEqual(count(WorkoutSet.self, context), 1)
        XCTAssertEqual(count(Exercise.self, context), 1)
    }

    /// 種目削除 → 配下のセットだけが削除され、残りの並び順が詰まる。
    func testDeleteExerciseCascadesAndRenumbers() throws {
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let exercise = makeExercise(context)
        let session = store.makeSession()
        let a = try store.addExercise(exercise, to: session)
        let b = try store.addExercise(exercise, to: session)
        let c = try store.addExercise(exercise, to: session)
        try store.addSet(to: b)
        store.save()

        try store.deleteExercise(b)
        store.save()
        let remaining = store.exercises(in: session)
        XCTAssertEqual(remaining.map(\.id), [a.id, c.id])
        XCTAssertEqual(remaining.map(\.order), [0, 1])
        XCTAssertEqual(count(WorkoutSet.self, context), 2)
    }

    /// ルーティン削除 → RoutineExercise だけが削除され、過去の履歴は残る。
    func testDeleteRoutineKeepsHistory() throws {
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let exercise = makeExercise(context)
        let session = store.makeSession()
        try store.addExercise(exercise, to: session)
        let routine = Routine(name: "ジムトレ 全身")
        context.insert(routine)
        context.insert(RoutineExercise(routineId: routine.id, exerciseId: exercise.id, order: 0,
                                       sets: [RoutineTargetSet(weightKg: 40, reps: 10)]))
        let otherRoutine = Routine(name: "宅トレ 腕")
        context.insert(otherRoutine)
        context.insert(RoutineExercise(routineId: otherRoutine.id, exerciseId: exercise.id, order: 0))
        store.save()

        try store.deleteRoutine(routine)
        store.save()
        XCTAssertEqual(count(Routine.self, context), 1)
        XCTAssertEqual(count(RoutineExercise.self, context), 1)
        XCTAssertEqual(count(WorkoutSession.self, context), 1)
        XCTAssertEqual(count(WorkoutExercise.self, context), 1)
        XCTAssertEqual(count(WorkoutSet.self, context), 1)
    }

    /// 種目マスタは削除せず非表示にする。履歴からの参照は残る。
    func testHideExerciseKeepsReference() throws {
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let exercise = makeExercise(context)
        let session = store.makeSession()
        let item = try store.addExercise(exercise, to: session)
        store.hide(exercise)
        store.save()
        XCTAssertTrue(exercise.isHidden)
        XCTAssertEqual(store.exercise(id: item.exerciseId)?.name, "ベンチプレス")
    }

    /// 中断復帰: 再起動（新しい ModelContext）後も実施中のセッションに戻れ、
    /// 完了済みのセットは完了のまま、未完了は未完了のまま残る。
    func testResumeInProgressSessionAfterRestart() throws {
        let sessionId: UUID
        do {
            let context = ModelContext(container)
            let store = WorkoutStore(context: context)
            let finished = store.makeSession(on: Date(timeIntervalSinceNow: -86_400))
            store.start(finished, at: Date(timeIntervalSinceNow: -86_400))
            store.finish(finished)
            let session = store.makeSession()
            let item = try store.addExercise(makeExercise(context), to: session)
            try store.addSet(to: item)
            store.sets(of: item)[0].isCompleted = true
            store.start(session)
            store.save()
            sessionId = session.id
        }

        let restarted = WorkoutStore(context: ModelContext(container))
        let resumed = try restarted.activeSession()
        XCTAssertEqual(resumed?.id, sessionId)
        XCTAssertNotNil(resumed?.startedAt)
        let item = restarted.exercises(in: try XCTUnwrap(resumed))[0]
        XCTAssertEqual(restarted.sets(of: item).map(\.isCompleted), [true, false])
    }

    /// 実施中のセッションがなければ nil。終了したセッションは復帰の対象外。
    func testNoActiveSessionAfterFinish() throws {
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let session = store.makeSession()
        store.start(session)
        store.finish(session)
        store.save()
        XCTAssertNil(try store.activeSession())
        XCTAssertEqual(session.status, .completed)
        XCTAssertNotNil(session.endedAt)
    }

    /// 指定日のセッションだけを返す。
    func testSessionsOnDay() throws {
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let today = Date()
        store.makeSession(on: today)
        store.makeSession(on: today.addingTimeInterval(-2 * 86_400))
        store.save()
        XCTAssertEqual(store.sessions(on: today).count, 1)
    }

    // MARK: - RoutineTargetSet の1件ずつの読み込み（ジャービスのレビュー指摘）

    /// 形式の崩れた1件があっても、ほかのセットの秒数・kcal は失われない。
    func testRoutineTargetSetMalformedElementKeepsOthers() throws {
        let item = RoutineExercise(routineId: UUID(), exerciseId: UUID(), order: 0)
        item.setsJSON = """
        [{"durationSec": 600, "kcal": 85}, {"durationSec": "abc", "kcal": 70}, null, {"reps": 15}]
        """
        XCTAssertEqual(item.sets, [
            RoutineTargetSet(durationSec: 600, kcal: 85),
            RoutineTargetSet(kcal: 70),
            RoutineTargetSet(reps: 15),
        ])
    }

    /// 数値の文字列は読み、真偽値や範囲外の値は nil とする。
    func testRoutineTargetSetLenientNumbers() throws {
        let item = RoutineExercise(routineId: UUID(), exerciseId: UUID(), order: 0)
        item.setsJSON = """
        [{"weightKg": "26.5", "reps": true, "durationSec": 1e300}]
        """
        XCTAssertEqual(item.sets, [RoutineTargetSet(weightKg: 26.5)])
    }

    /// JSON として読めないときは空配列。
    func testRoutineTargetSetInvalidJSON() throws {
        let item = RoutineExercise(routineId: UUID(), exerciseId: UUID(), order: 0)
        item.setsJSON = "not json"
        XCTAssertEqual(item.sets, [])
    }
}

/// 保存の失敗（レビュー指摘）。失敗した操作だけを戻し、ほかの未保存の入力は残す。
final class WorkoutStoreSaveTests: XCTestCase {

    private struct SaveFailure: Error {}

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: WorkoutStore!
    private var failing: WorkoutStore!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        store = WorkoutStore(context: context)
        failing = WorkoutStore(context: context, saveHandler: { throw SaveFailure() })
    }

    override func tearDownWithError() throws {
        failing = nil
        store = nil
        context = nil
        container = nil
    }

    private func exercise(_ name: String) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: .chest, tool: .machine,
                            partDetail: "", recordType: .weightReps, mets: 4)
        context.insert(item)
        return item
    }

    func testStartAndFinishAndSave() throws {
        let session = store.makeSession(on: Date())
        XCTAssertEqual(store.startAndSave(session), .started)
        XCTAssertEqual(session.status, .inProgress)
        XCTAssertTrue(store.finishAndSave(session))
        XCTAssertEqual(session.status, .completed)
        XCTAssertNotNil(session.endedAt)
    }

    func testStartAndFinishRestoreOnFailure() throws {
        let session = store.makeSession(on: Date())
        XCTAssertEqual(failing.startAndSave(session), .failed)
        XCTAssertEqual(session.status, .planned)
        XCTAssertNil(session.startedAt)
        XCTAssertEqual(store.startAndSave(session), .started)
        XCTAssertFalse(failing.finishAndSave(session))
        XCTAssertEqual(session.status, .inProgress)
        XCTAssertNil(session.endedAt)
    }

    /// セット追加の保存に失敗したら、追加したセットだけを取り除く。入力中の重量は残る。
    func testAddSetFailureRemovesOnlyNewSet() throws {
        let session = store.makeSession(on: Date())
        let item = try store.addExercise(exercise("ベンチプレス"), to: session)
        XCTAssertTrue(store.save())
        store.sets(of: item)[0].weightKg = 40          // 未保存の入力
        XCTAssertFalse(failing.addSetAndSave(to: item))
        XCTAssertEqual(store.sets(of: item).count, 1)
        XCTAssertEqual(store.sets(of: item)[0].weightKg, 40)
        XCTAssertTrue(store.addSetAndSave(to: item))   // 再試行できる
        XCTAssertEqual(store.sets(of: item).count, 2)
    }

    /// セット削除の保存に失敗したら、同じ値のセットを戻す。
    func testRemoveLastSetFailureRestoresValues() throws {
        let session = store.makeSession(on: Date())
        let item = try store.addExercise(exercise("ベンチプレス"), to: session)
        let second = try store.addSet(to: item)
        second.weightKg = 50
        second.reps = 8
        second.isCompleted = true
        XCTAssertTrue(store.save())
        item.memo = "フォーム確認"                       // 未保存の入力
        XCTAssertFalse(failing.removeLastSetAndSave(from: item))
        let sets = store.sets(of: item)
        XCTAssertEqual(sets.count, 2)
        XCTAssertEqual(sets[1].weightKg, 50)
        XCTAssertEqual(sets[1].reps, 8)
        XCTAssertTrue(sets[1].isCompleted)
        XCTAssertEqual(item.memo, "フォーム確認")
        XCTAssertTrue(store.removeLastSetAndSave(from: item))
        XCTAssertEqual(store.sets(of: item).count, 1)
    }

    /// 1回目の保存（それまでの入力）は通し、2回目（操作）で失敗させる。
    private func failingOnSecondSave() -> WorkoutStore {
        var calls = 0
        let context = self.context!
        return WorkoutStore(context: context, saveHandler: {
            calls += 1
            if calls >= 2 { throw SaveFailure() }
            try context.save()
        })
    }

    /// 記録全体の削除に失敗したら、削除だけを取り消す。ほかのセッションの未保存のメモは残る。
    func testDeleteSessionFailureKeepsOtherInput() throws {
        let session = store.makeSession(on: Date())
        let item = try store.addExercise(exercise("A"), to: session)
        store.sets(of: item)[0].weightKg = 40
        let other = store.makeSession(on: Date())
        XCTAssertTrue(store.save())
        other.memo = "未保存のメモ"

        XCTAssertFalse(failingOnSecondSave().deleteSessionAndSave(session))
        XCTAssertNotNil(store.session(id: session.id))
        XCTAssertEqual(store.exercises(in: session).count, 1)
        XCTAssertEqual(store.sets(of: item).map(\.weightKg), [40])
        XCTAssertEqual(other.memo, "未保存のメモ")

        XCTAssertTrue(store.deleteSessionAndSave(session))
        XCTAssertNil(store.session(id: session.id))
        XCTAssertEqual(store.sets(of: item).count, 0)
    }

    /// 最初の保存に失敗したら、何もせずに false。入力は残る。
    func testDeleteSessionFirstSaveFailureChangesNothing() throws {
        let session = store.makeSession(on: Date())
        XCTAssertTrue(store.save())
        session.memo = "未保存"
        XCTAssertFalse(failing.deleteSessionAndSave(session))
        XCTAssertNotNil(store.session(id: session.id))
        XCTAssertEqual(session.memo, "未保存")
    }

    /// メニュー追加に失敗したら、追加だけを取り消す。お気に入りの変更は残る。
    func testAddExercisesFailureKeepsFavorite() throws {
        let bench = exercise("ベンチプレス")
        XCTAssertTrue(store.save())
        bench.isFavorite = true
        let day = Date()

        XCTAssertNil(failingOnSecondSave().addExercisesAndSave([bench], on: day))
        XCTAssertEqual(store.sessions(on: day).count, 0)
        XCTAssertTrue(bench.isFavorite)

        let session = store.addExercisesAndSave([bench], on: day)
        XCTAssertNotNil(session)
        XCTAssertEqual(store.exercises(in: session!).count, 1)
    }

    /// 種目削除の保存に失敗したら、種目・セット・並び順を戻す。
    func testDeleteExerciseFailureRestoresOrderAndSets() throws {
        let session = store.makeSession(on: Date())
        let first = try store.addExercise(exercise("A"), to: session)
        let middle = try store.addExercise(exercise("B"), to: session)
        let last = try store.addExercise(exercise("C"), to: session)
        store.sets(of: middle)[0].weightKg = 30
        middle.memo = "メモ"
        XCTAssertTrue(store.save())
        let middleExerciseId = middle.exerciseId

        XCTAssertFalse(failing.deleteExerciseAndSave(middle))
        let items = store.exercises(in: session)
        XCTAssertEqual(items.map(\.order), [0, 1, 2])
        XCTAssertEqual(items.map(\.exerciseId), [first.exerciseId, middleExerciseId, last.exerciseId])
        XCTAssertEqual(items[1].memo, "メモ")
        XCTAssertEqual(store.sets(of: items[1]).map(\.weightKg), [30])

        XCTAssertTrue(store.deleteExerciseAndSave(items[1]))
        XCTAssertEqual(store.exercises(in: session).map(\.exerciseId), [first.exerciseId, last.exerciseId])
    }
}
