import XCTest
import SwiftData
@testable import FitLog

/// MYルーティン（S07・S16・S19・S20）をテストする（SPEC.md §3 S07）。
final class RoutineTests: XCTestCase {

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
            Routine.self, RoutineExercise.self,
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

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 18))!
    }

    private func exercise(_ name: String, _ part: BodyPart = .chest, _ type: RecordType = .weightReps,
                          rest: Int = 60) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: part, tool: .machine,
                            partDetail: "", recordType: type, mets: 4, defaultRestSec: rest)
        context.insert(item)
        return item
    }

    /// 保存の2回目（操作の保存）だけ失敗する store。
    private func failingSecondSave() -> WorkoutStore {
        var failing = store!
        var calls = 0
        failing.saveHandler = {
            calls += 1
            if calls == 2 { throw CocoaError(.fileWriteUnknown) }
            try self.context.save()
        }
        return failing
    }

    // MARK: - S19 作成・名前

    /// 名前は前後の空白を除き、空なら作らない。新しいルーティンはリストの末尾。
    func testCreateRoutine() throws {
        XCTAssertNil(store.createRoutineAndSave(name: "   "))
        let first = try XCTUnwrap(store.createRoutineAndSave(name: "  宅トレ 全身 "))
        let second = try XCTUnwrap(store.createRoutineAndSave(name: "ジムトレ 腕"))
        XCTAssertEqual(first.name, "宅トレ 全身")
        XCTAssertLessThan(first.order, second.order)
        XCTAssertEqual(try store.routineSummaries().map(\.routine.name), ["宅トレ 全身", "ジムトレ 腕"])
    }

    /// 名前の変更。空にはしない。保存に失敗したら元の名前に戻す。
    func testRenameRoutine() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "宅トレ"))
        XCTAssertFalse(store.renameRoutineAndSave(routine, to: " "))
        XCTAssertEqual(routine.name, "宅トレ")
        XCTAssertTrue(store.renameRoutineAndSave(routine, to: "宅トレ 全身"))
        XCTAssertEqual(routine.name, "宅トレ 全身")
        XCTAssertFalse(failingSecondSave().renameRoutineAndSave(routine, to: "別名"))
        XCTAssertEqual(routine.name, "宅トレ 全身")
    }

    // MARK: - S19/S20 種目の追加

    /// メニューから足すと、記録タイプに合った空の目標セット1つで末尾に入る。一覧の種目数と部位（定義順）。
    func testAddExercisesFromMenu() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "全身"))
        let squat = exercise("スクワット", .legs), bench = exercise("ベンチプレス", .chest)
        let bike = exercise("バイク", .cardio, .timeKcal)
        XCTAssertTrue(store.addExercisesToRoutineAndSave([squat, bench], routineId: routine.id))
        XCTAssertTrue(store.addExercisesToRoutineAndSave([bike], routineId: routine.id))
        let entries = try store.routineEntries(routineId: routine.id)
        XCTAssertEqual(entries.map { $0.exercise?.name }, ["スクワット", "ベンチプレス", "バイク"])
        XCTAssertEqual(entries.map(\.item.order), [0, 1, 2])
        XCTAssertEqual(entries[0].item.sets, [RoutineTargetSet(weightKg: 0, reps: 0)])
        XCTAssertEqual(entries[2].item.sets, [RoutineTargetSet(durationSec: 0, kcal: 0)])
        let summary = try XCTUnwrap(store.routineSummaries().first)
        XCTAssertEqual(summary.exerciseCount, 3)
        XCTAssertEqual(summary.bodyParts, [.chest, .legs, .cardio])
    }

    /// 履歴から足すと、そのときのセット（記録タイプで使う項目だけ）が目標になる。種目マスタのない記録は足さない。
    func testAddExercisesFromHistory() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "胸"))
        let bench = exercise("ベンチプレス")
        let session = store.makeSession(on: day(9))
        store.start(session, at: day(9))
        store.finish(session, at: day(9).addingTimeInterval(1800))
        let item = try store.addExercise(bench, to: session)
        let first = try store.fetchSets(of: item)[0]
        first.weightKg = 55; first.reps = 8; first.durationSec = 30; first.setCompleted(true)
        let second = try store.addSet(to: item)
        second.weightKg = 60; second.reps = 6
        store.save()

        let picked = try store.historySessions().flatMap(\.items)
        XCTAssertTrue(store.addHistoryToRoutineAndSave(picked, routineId: routine.id))
        let entry = try XCTUnwrap(store.routineEntries(routineId: routine.id).first)
        XCTAssertEqual(entry.item.sets, [RoutineTargetSet(weightKg: 55, reps: 8), RoutineTargetSet(weightKg: 60, reps: 6)])

        let orphan = HistoryItem(item: item, exercise: nil, sets: [])
        XCTAssertFalse(store.addHistoryToRoutineAndSave([orphan], routineId: routine.id))
    }

    // MARK: - S20 目標セット・種目の削除

    /// セットの追加は直前の値を引き継ぐ。削除は最後の1つを残す。
    func testTargetSets() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "胸"))
        let bench = exercise("ベンチプレス")
        XCTAssertTrue(store.addExercisesToRoutineAndSave([bench], routineId: routine.id))
        let item = try XCTUnwrap(store.routineItems(routineId: routine.id).first)
        store.setTargets([RoutineTargetSet(weightKg: 40, reps: 10)], of: item)
        XCTAssertTrue(store.addTargetSetAndSave(to: item, recordType: .weightReps))
        XCTAssertEqual(item.sets, [RoutineTargetSet(weightKg: 40, reps: 10), RoutineTargetSet(weightKg: 40, reps: 10)])
        XCTAssertTrue(store.removeLastTargetSetAndSave(from: item))
        XCTAssertTrue(store.removeLastTargetSetAndSave(from: item))
        XCTAssertEqual(item.sets.count, 1)
        // 追加の保存に失敗したら元に戻す
        XCTAssertFalse(failingSecondSave().addTargetSetAndSave(to: item, recordType: .weightReps))
        XCTAssertEqual(item.sets.count, 1)
    }

    /// 種目を削除すると並び順を詰める。保存に失敗したら種目と並び順を戻す。
    func testDeleteRoutineExercise() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "全身"))
        let a = exercise("A"), b = exercise("B"), c = exercise("C")
        XCTAssertTrue(store.addExercisesToRoutineAndSave([a, b, c], routineId: routine.id))
        let items = try store.routineItems(routineId: routine.id)

        XCTAssertFalse(failingSecondSave().deleteRoutineExerciseAndSave(items[1]))
        XCTAssertEqual(try store.routineItems(routineId: routine.id).map(\.order), [0, 1, 2])

        XCTAssertTrue(store.deleteRoutineExerciseAndSave(items[1]))
        let left = try store.routineEntries(routineId: routine.id)
        XCTAssertEqual(left.map { $0.exercise?.name }, ["A", "C"])
        XCTAssertEqual(left.map(\.item.order), [0, 1])
    }

    // MARK: - S16 コピー・削除

    /// コピーは種目と目標セットごと、名前は「〜のコピー」で末尾に。元は変わらない。
    func testCopyRoutine() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "宅トレ 腕"))
        let curl = exercise("カール", .biceps)
        XCTAssertTrue(store.addExercisesToRoutineAndSave([curl], routineId: routine.id))
        let item = try XCTUnwrap(store.routineItems(routineId: routine.id).first)
        store.setTargets([RoutineTargetSet(weightKg: 10, reps: 12)], of: item)

        let copy = try XCTUnwrap(store.copyRoutineAndSave(routine))
        XCTAssertEqual(copy.name, "宅トレ 腕のコピー")
        XCTAssertNotEqual(copy.id, routine.id)
        let copied = try store.routineItems(routineId: copy.id)
        XCTAssertEqual(copied.map(\.exerciseId), [curl.id])
        XCTAssertEqual(copied.first?.sets, [RoutineTargetSet(weightKg: 10, reps: 12)])
        XCTAssertEqual(try store.routineItems(routineId: routine.id).count, 1)
        XCTAssertEqual(try store.routineSummaries().map(\.routine.name), ["宅トレ 腕", "宅トレ 腕のコピー"])
    }

    /// 削除すると種目も消える。過去のトレーニング記録は残る。保存に失敗したら同じ内容で戻す。
    func testDeleteRoutine() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "胸"))
        let bench = exercise("ベンチプレス")
        XCTAssertTrue(store.addExercisesToRoutineAndSave([bench], routineId: routine.id))
        let session = try XCTUnwrap(store.loadRoutineAndSave(routine, on: day(12), calendar: calendar))

        var failing = store!
        var calls = 0
        failing.saveHandler = {
            calls += 1
            if calls == 2 { throw CocoaError(.fileWriteUnknown) }
            try self.context.save()
        }
        XCTAssertFalse(failing.deleteRoutineAndSave(routine))
        XCTAssertEqual(try store.routineSummaries().first?.exerciseCount, 1)

        let restored = try XCTUnwrap(store.fetchRoutine(id: routine.id))
        XCTAssertTrue(store.deleteRoutineAndSave(restored))
        XCTAssertTrue(try store.routineSummaries().isEmpty)
        XCTAssertTrue(try store.routineItems(routineId: routine.id).isEmpty)
        XCTAssertEqual(try store.fetchExercises(sessionId: session.id).count, 1)
    }

    // MARK: - S07 ルーティンから選択

    /// 予定へ読み込む：目標セットが未完了のセットになり、休憩は種目の初期値。既存の予定の末尾に足す。
    /// 種目マスタのない種目は読み込まない。読み込める種目がなければ nil。
    func testLoadRoutineIntoPlan() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "胸と脚"))
        let bench = exercise("ベンチプレス", rest: 90), squat = exercise("スクワット", .legs, rest: 120)
        let gone = exercise("消えた種目")
        XCTAssertTrue(store.addExercisesToRoutineAndSave([bench, gone, squat], routineId: routine.id))
        let items = try store.routineItems(routineId: routine.id)
        store.setTargets([RoutineTargetSet(weightKg: 50, reps: 10), RoutineTargetSet(weightKg: 55, reps: 8)], of: items[0])
        context.delete(gone)
        store.save()

        let row = exercise("ロウ", .back)
        let plan = try store.addExercises([row], on: day(12), calendar: calendar)
        store.save()

        let session = try XCTUnwrap(store.loadRoutineAndSave(routine, on: day(12), calendar: calendar))
        XCTAssertEqual(session.id, plan.id)
        let loaded = try store.fetchExercises(sessionId: session.id)
        XCTAssertEqual(loaded.map(\.exerciseId), [row.id, bench.id, squat.id])
        XCTAssertEqual(loaded.map(\.order), [0, 1, 2])
        XCTAssertEqual(loaded[1].restSec, 90)
        let sets = try store.fetchSets(of: loaded[1])
        XCTAssertEqual(sets.map(\.weightKg), [50, 55])
        XCTAssertEqual(sets.map(\.reps), [10, 8])
        XCTAssertFalse(sets.contains(where: \.isCompleted))

        let empty = try XCTUnwrap(store.createRoutineAndSave(name: "空"))
        XCTAssertNil(store.loadRoutineAndSave(empty, on: day(12), calendar: calendar))
    }

    // MARK: - レビュー対応（24c724b）

    /// 回数は整数だけ・範囲内だけ。大きな数を貼り付けても落ちずに nil（今の値を残す）。
    /// 重さ・kcal は非有限値や範囲外、小数3桁以上を読まない。
    func testTargetInputValidation() {
        XCTAssertNil(RoutineTargetInput.reps("99999999999999999999999999"))
        XCTAssertNil(RoutineTargetInput.reps("12.5"))
        XCTAssertNil(RoutineTargetInput.reps("-1"))
        XCTAssertNil(RoutineTargetInput.reps("1e3"))
        XCTAssertNil(RoutineTargetInput.reps("１２"))
        XCTAssertNil(RoutineTargetInput.reps("10000"))
        XCTAssertNil(RoutineTargetInput.reps(""))
        XCTAssertEqual(RoutineTargetInput.reps(" 12 "), 12)
        XCTAssertEqual(RoutineTargetInput.reps("9999"), 9999)

        for bad in ["inf", "nan", "1e400", "-5", "10000", "55.555", "1.2.3", "", "999999999999999999999"] {
            XCTAssertNil(RoutineTargetInput.weight(bad), bad)
        }
        XCTAssertEqual(RoutineTargetInput.weight("55.5"), 55.5)
        XCTAssertEqual(RoutineTargetInput.weight("55,25"), 55.25)
        XCTAssertEqual(RoutineTargetInput.weight("0"), 0)
        XCTAssertEqual(RoutineTargetInput.kcal("70"), 70)
        XCTAssertNil(RoutineTargetInput.kcal("nan"))
        XCTAssertEqual(RoutineTargetInput.text(55.5), "55.5")
        XCTAssertEqual(RoutineTargetInput.text(40), "40")
        XCTAssertEqual(RoutineTargetInput.text(.infinity), "0")
    }

    /// S19：作成済みのルーティンを読み込めなかったら、新しく作らずに失敗にする。
    func testPrepareRoutineDoesNotCreateOnLoadError() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "宅トレ"))
        let failed = store.prepareRoutineForPick(existingId: routine.id, name: "宅トレ 全身",
                                                 fetch: { _ in throw CocoaError(.fileReadUnknown) })
        XCTAssertEqual(failed.failureValue, .loadFailed)
        XCTAssertEqual(try store.routineSummaries().count, 1)
        XCTAssertEqual(routine.name, "宅トレ")

        // 読めれば同じルーティンの名前を合わせる
        let same = store.prepareRoutineForPick(existingId: routine.id, name: "宅トレ 全身")
        XCTAssertEqual(same.successValue?.id, routine.id)
        XCTAssertEqual(routine.name, "宅トレ 全身")
        XCTAssertEqual(try store.routineSummaries().count, 1)

        // 名前が空なら何もしない。見つからない（ほかで削除された）ときだけ作り直す
        XCTAssertEqual(store.prepareRoutineForPick(existingId: routine.id, name: " ").failureValue, .invalidName)
        let recreated = store.prepareRoutineForPick(existingId: UUID(), name: "新しい")
        XCTAssertNotNil(recreated.successValue)
        XCTAssertEqual(try store.routineSummaries().count, 2)

        // 保存に失敗したら失敗を返し、名前は元のまま
        XCTAssertEqual(failingSecondSave().prepareRoutineForPick(existingId: routine.id, name: "別名").failureValue,
                       .saveFailed)
        XCTAssertEqual(routine.name, "宅トレ 全身")
    }

    /// S20：保存に失敗しても、ルーティンへ反映した目標セットは残し、false を返す（選択画面へ進まない）。再試行で保存できる。
    func testSaveRoutineEditsKeepsInputOnFailure() throws {
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "胸"))
        let bench = exercise("ベンチプレス")
        XCTAssertTrue(store.addExercisesToRoutineAndSave([bench], routineId: routine.id))
        let item = try XCTUnwrap(store.routineItems(routineId: routine.id).first)
        store.setTargets([RoutineTargetSet(weightKg: 62.5, reps: 5)], of: item)

        var failing = store!
        failing.saveHandler = { throw CocoaError(.fileWriteUnknown) }
        XCTAssertFalse(failing.saveRoutineEdits(routine, name: "胸の日"))
        XCTAssertEqual(item.sets, [RoutineTargetSet(weightKg: 62.5, reps: 5)])
        XCTAssertEqual(routine.name, "胸")
        XCTAssertFalse(failingSecondSave().saveRoutineEdits(routine, name: "胸の日"))
        XCTAssertEqual(routine.name, "胸")

        XCTAssertTrue(store.saveRoutineEdits(routine, name: "胸の日"))
        XCTAssertEqual(routine.name, "胸の日")
        XCTAssertTrue(store.saveRoutineEdits(routine, name: "  "))   // 空の名前では名前を変えない
        XCTAssertEqual(routine.name, "胸の日")
        XCTAssertEqual(try store.routineItems(routineId: routine.id).first?.sets, [RoutineTargetSet(weightKg: 62.5, reps: 5)])
    }

    // MARK: - レビュー対応（7d81629）

    /// 数値の表示：既存データや履歴の巨大な有限値でも落ちず、12345.67 を丸めずに出す。
    func testNumberTextHandlesLargeAndPreciseValues() {
        XCTAssertEqual(RoutineTargetInput.text(12345.67), "12345.67")
        XCTAssertEqual(RoutineTargetInput.text(99999), "99999")
        XCTAssertEqual(RoutineTargetInput.text(55.5), "55.5")
        XCTAssertEqual(RoutineTargetInput.text(1e20), "100000000000000000000")
        XCTAssertFalse(RoutineTargetInput.text(.greatestFiniteMagnitude).isEmpty)
        XCTAssertEqual(RoutineTargetInput.text(-0.0), "0")
        XCTAssertEqual(RoutineTargetInput.text(.nan), "0")
        XCTAssertEqual(NumberText.trimmed(48.125, fractionDigits: 2), "48.13")
        XCTAssertEqual(NumberText.trimmed(52.46, fractionDigits: 1), "52.5")
        XCTAssertEqual(NumberText.trimmed(1e300, fractionDigits: 1).count, 301)
        // ほかの画面の表示も同じ書式で、巨大な値でも落ちない
        XCTAssertEqual(ExerciseText.kg(48.125), "48.13")
        XCTAssertFalse(ExerciseText.kg(1e30).isEmpty)
        XCTAssertEqual(Calculations.formatKg(52.5), "52.5")
        XCTAssertFalse(Calculations.formatKg(.greatestFiniteMagnitude).isEmpty)
    }

    /// 保存できなかったルーティン名は、画面を閉じても残り、次に開いたときに戻せる。保存できたら消す。
    @MainActor
    func testRoutineNameDraftsSurviveScreen() {
        let id = UUID(), other = UUID()
        XCTAssertNil(RoutineNameDrafts.draft(for: id))
        RoutineNameDrafts.keep("胸の日", for: id)
        XCTAssertEqual(RoutineNameDrafts.draft(for: id), "胸の日")
        XCTAssertNil(RoutineNameDrafts.draft(for: other))
        RoutineNameDrafts.clear(for: id)
        XCTAssertNil(RoutineNameDrafts.draft(for: id))
    }

    // MARK: - 画面の補助

    /// 種目を足し終えたら、作成・選択の画面を閉じて編集を開く（すでに編集の上なら戻るだけ）。
    func testShowRoutineNavigation() {
        let id = UUID()
        let navigator = AppNavigator()
        navigator.path = [.routineCreate, .routineMenuSelect(routineId: id)]
        navigator.showRoutine(id: id)
        XCTAssertEqual(navigator.path, [.routineEdit(routineId: id)])

        navigator.path = [.routineEdit(routineId: id), .routineHistorySelect(routineId: id)]
        navigator.showRoutine(id: id)
        XCTAssertEqual(navigator.path, [.routineEdit(routineId: id)])

        // S04 → S07 → 編集では、選択画面を閉じる
        let day = Date()
        navigator.path = [.addTraining(day: day), .routineSelect(day: day)]
        navigator.showWorkout(sessionId: id)
        XCTAssertEqual(navigator.path, [.workout(sessionId: id)])
    }

    /// 目標セット表の列（完了列はない）。名前の判定とコピー名。
    func testColumnsAndNames() {
        XCTAssertEqual(RoutineColumns.titles(for: .weightReps), ["セット", "kg", "回"])
        XCTAssertEqual(RoutineColumns.titles(for: .timeKcal), ["セット", "時間", "kcal"])
        XCTAssertNil(WorkoutStore.routineName(" \n"))
        XCTAssertEqual(WorkoutStore.routineName(" 腕 "), "腕")
        XCTAssertEqual(WorkoutStore.copyName(of: "腕"), "腕のコピー")
    }
}

private extension Result {
    var successValue: Success? { if case .success(let value) = self { return value } else { return nil } }
    var failureValue: Failure? { if case .failure(let error) = self { return error } else { return nil } }
}
