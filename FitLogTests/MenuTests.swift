import XCTest
import SwiftData
@testable import FitLog

/// S15 メニュー（本人確定の A案）をテストする（SPEC.md §3 S15）。
final class MenuTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: WorkoutStore!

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

    private func standard(_ name: String, _ part: BodyPart = .chest, rest: Int = 90) -> Exercise {
        let item = Exercise(catalogId: "E900", name: name, category: part, tool: .barbell, partDetail: "大胸筋",
                            recordType: .weightReps, mets: 6, defaultRestSec: rest, sortOrder: 0, animationPattern: "P01")
        context.insert(item)
        return item
    }

    private func draft(_ name: String = "ケーブルクロス", type: RecordType = .weightReps) -> CustomExerciseDraft {
        CustomExerciseDraft(name: name, category: .chest, tool: .cable, partDetail: "大胸筋", recordType: type,
                            mets: 4.5, defaultRestSec: 60, animationPattern: "P04")
    }

    // MARK: - 作成

    /// 自作種目は正しい入力のときだけ作る。自作の印と、標準と重ならないカタログIDを付けて末尾に置く。
    func testCreateCustomExercise() throws {
        let bench = standard("ベンチプレス")
        let created = try XCTUnwrap(store.createCustomExerciseAndSave(draft("  ケーブルクロス ")))
        XCTAssertTrue(created.isCustom)
        XCTAssertEqual(created.name, "ケーブルクロス")
        XCTAssertTrue(created.catalogId.hasPrefix("CUSTOM-"))
        XCTAssertGreaterThan(created.sortOrder, bench.sortOrder)
        XCTAssertEqual(created.animationPattern, "P04")

        var bad = draft(" ")
        XCTAssertNotNil(bad.problem)
        XCTAssertNil(store.createCustomExerciseAndSave(bad))
        bad = draft(); bad.mets = .nan
        XCTAssertNil(store.createCustomExerciseAndSave(bad))
        bad = draft(); bad.mets = 31
        XCTAssertNotNil(bad.problem)
        bad = draft(); bad.defaultRestSec = 45
        XCTAssertNotNil(bad.problem)
        bad = draft(); bad.animationPattern = "P99"
        XCTAssertNotNil(bad.problem)
        bad = draft(String(repeating: "あ", count: 41))
        XCTAssertNotNil(bad.problem)
        XCTAssertEqual(AnimationPatternCatalog.all.count, 31)
    }

    // MARK: - 編集（自作のみ）

    /// 標準種目は編集できない（何も変わらない）。
    func testStandardExerciseIsNotEditable() {
        let bench = standard("ベンチプレス")
        var change = CustomExerciseDraft(bench)
        change.name = "別名"
        XCTAssertEqual(store.updateCustomExerciseAndSave(bench, with: change), .notEditable)
        XCTAssertEqual(bench.name, "ベンチプレス")
        XCTAssertFalse(bench.isCustom)
    }

    /// まだ使われていない自作種目は、記録方式も含めて編集できる。
    func testEditUnusedCustomExercise() throws {
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        XCTAssertFalse(try store.isRecordTypeLocked(custom))
        var change = draft("ケーブルフライ", type: .repsOnly)
        change.defaultRestSec = 90
        XCTAssertEqual(store.updateCustomExerciseAndSave(custom, with: change), .updated)
        XCTAssertEqual(custom.name, "ケーブルフライ")
        XCTAssertEqual(custom.recordType, .repsOnly)
        XCTAssertEqual(custom.defaultRestSec, 90)
    }

    /// 記録のある自作種目は記録方式を変えられない（ほかの項目は変えられる）。過去の記録はそのまま。
    func testRecordedExerciseKeepsRecordType() throws {
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        let session = store.makeSession()
        let item = try store.addExercise(custom, to: session)
        let set = try store.fetchSets(of: item)[0]
        set.weightKg = 30; set.reps = 12; set.setCompleted(true)
        store.save()
        XCTAssertTrue(try store.isRecordTypeLocked(custom))

        XCTAssertEqual(store.updateCustomExerciseAndSave(custom, with: draft(type: .timeKcal)), .recordTypeLocked)
        XCTAssertEqual(custom.recordType, .weightReps)
        XCTAssertEqual(store.updateCustomExerciseAndSave(custom, with: draft("ケーブルクロス（高）")), .updated)
        XCTAssertEqual(custom.name, "ケーブルクロス（高）")

        // 記録方式を変えるときは別の種目として作る。元の種目と記録はそのまま
        let variant = try XCTUnwrap(store.createCustomExerciseAndSave(draft("ケーブルクロス（時間）", type: .timeOnly)))
        XCTAssertNotEqual(variant.id, custom.id)
        XCTAssertEqual(item.exerciseId, custom.id)
        XCTAssertEqual(custom.recordType, .weightReps)
        XCTAssertEqual(try store.fetchSets(of: item).first?.weightKg, 30)
        XCTAssertFalse(try store.isRecordTypeLocked(variant))
    }

    /// ルーティンで使われている自作種目も記録方式を変えられない（目標セットの形を守る）。
    func testRoutineUsageLocksRecordType() throws {
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "胸"))
        XCTAssertTrue(store.addExercisesToRoutineAndSave([custom], routineId: routine.id))
        XCTAssertTrue(try store.isRecordTypeLocked(custom))
        XCTAssertEqual(store.updateCustomExerciseAndSave(custom, with: draft(type: .repsOnly)), .recordTypeLocked)
    }

    /// 編集の保存に失敗したら、元の値に戻す。
    func testEditSaveFailureRestoresValues() throws {
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        var failing = store!
        var calls = 0
        failing.saveHandler = {
            calls += 1
            if calls == 2 { throw CocoaError(.fileWriteUnknown) }
            try self.context.save()
        }
        XCTAssertEqual(failing.updateCustomExerciseAndSave(custom, with: draft("別名", type: .repsOnly)), .saveFailed)
        XCTAssertEqual(custom.name, "ケーブルクロス")
        XCTAssertEqual(custom.recordType, .weightReps)
        XCTAssertEqual(store.updateCustomExerciseAndSave(custom, with: draft(" ")), .invalid("種目名を入力してください"))
    }

    // MARK: - 標準種目の操作

    /// 自作へのコピー：自作の新しい種目になり、元の標準種目と記録は変わらない。休憩は選択肢に合わせる。
    func testCopyStandardToCustom() throws {
        let bench = standard("ベンチプレス", rest: 100)
        let session = store.makeSession()
        let item = try store.addExercise(bench, to: session)
        store.save()

        let copy = try XCTUnwrap(store.copyToCustomAndSave(bench))
        XCTAssertTrue(copy.isCustom)
        XCTAssertNotEqual(copy.id, bench.id)
        XCTAssertEqual(copy.name, "ベンチプレス（自作）")
        XCTAssertEqual(copy.category, .chest)
        XCTAssertEqual(copy.recordType, .weightReps)
        XCTAssertEqual(copy.animationPattern, "P01")
        XCTAssertTrue(RestOptions.seconds.contains(copy.defaultRestSec))
        XCTAssertFalse(bench.isCustom)
        XCTAssertEqual(item.exerciseId, bench.id)
        XCTAssertFalse(try store.isRecordTypeLocked(copy))
        XCTAssertLessThanOrEqual(WorkoutStore.customCopyName(of: String(repeating: "あ", count: 50)).count,
                                 CustomExerciseDraft.maxNameLength)
    }

    /// 標準種目のお気に入り・非表示・メニューに戻す。非表示にしても記録は残る。
    func testFavoriteHideAndUnhide() throws {
        let bench = standard("ベンチプレス")
        let session = store.makeSession()
        _ = try store.addExercise(bench, to: session)
        store.save()
        XCTAssertTrue(store.toggleFavoriteAndSave(bench))
        XCTAssertTrue(bench.isFavorite)
        XCTAssertTrue(store.hideAndSave(bench))
        XCTAssertTrue(bench.isHidden)
        XCTAssertEqual(try store.fetchExercises(sessionId: session.id).count, 1)
        XCTAssertTrue(store.unhideAndSave(bench))
        XCTAssertFalse(bench.isHidden)
    }

    // MARK: - 絞り込み

    /// 全て（非表示を除く）／お気に入り／自作／非表示（非表示だけ）。検索・部位も効く。
    func testMenuListFilter() throws {
        let bench = standard("ベンチプレス")
        let squat = standard("スクワット", .legs)
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        bench.isFavorite = true
        squat.isHidden = true
        let all = [bench, squat, custom]

        XCTAssertEqual(MenuListFilter.all.apply(all, search: "", category: nil).map(\.name), ["ベンチプレス", "ケーブルクロス"])
        XCTAssertEqual(MenuListFilter.favorites.apply(all, search: "", category: nil).map(\.name), ["ベンチプレス"])
        XCTAssertEqual(MenuListFilter.custom.apply(all, search: "", category: nil).map(\.name), ["ケーブルクロス"])
        XCTAssertEqual(MenuListFilter.hidden.apply(all, search: "", category: nil).map(\.name), ["スクワット"])
        XCTAssertEqual(MenuListFilter.all.apply(all, search: "ケーブル", category: nil).map(\.name), ["ケーブルクロス"])
        XCTAssertTrue(MenuListFilter.all.apply(all, search: "", category: .legs).isEmpty)
        XCTAssertTrue(MenuFilter.apply(all, search: "", category: nil, favoritesOnly: false).allSatisfy { !$0.isHidden })
    }

    // MARK: - レビュー対応（c5c4ed3）

    /// 記録のある自作種目のカテゴリーを変えるときは、過去の表示が変わることを保存前に説明する（記録がなければ出さない）。
    func testCategoryChangeImpactIsExplained() throws {
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        var toBack = draft(); toBack.category = .back
        XCTAssertTrue(try store.editImpacts(of: custom, with: toBack).isEmpty)   // まだ記録がない

        let routine = try XCTUnwrap(store.createRoutineAndSave(name: "胸"))
        XCTAssertTrue(store.addExercisesToRoutineAndSave([custom], routineId: routine.id))
        XCTAssertTrue(try store.editImpacts(of: custom, with: toBack).isEmpty)   // ルーティンだけなら過去の記録は変わらない

        for _ in 0..<2 {
            let session = store.makeSession()
            _ = try store.addExercise(custom, to: session)
        }
        store.save()
        let impacts = try store.editImpacts(of: custom, with: toBack)
        XCTAssertEqual(impacts, [.categoryChangesHistory(from: .chest, to: .back, records: 2)])
        let message = impacts[0].message
        XCTAssertTrue(message.contains("記録が2件"))
        XCTAssertTrue(message.contains("「胸」から「背中」"))
        XCTAssertTrue(message.contains("別の種目として作成"))
        XCTAssertTrue(try store.editImpacts(of: custom, with: draft("改名だけ")).isEmpty)   // カテゴリーが同じなら出さない
    }

    /// 説明のうえで保存すれば編集できる（過去の記録も新しい部位で数える）。別の種目として作れば過去の表示はそのまま。
    func testCategoryChangeSaveOrVariant() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 18))!
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        let session = store.makeSession(on: day)
        let item = try store.addExercise(custom, to: session)
        try store.fetchSets(of: item)[0].setCompleted(true)
        store.save()

        // 別の種目として作る：元の種目と過去の部位はそのまま
        var variant = draft("ケーブルロウ"); variant.category = .back
        let created = try XCTUnwrap(store.createCustomExerciseAndSave(variant))
        XCTAssertEqual(custom.category, .chest)
        XCTAssertEqual(try store.bodyParts(on: day, calendar: calendar), [.chest])
        XCTAssertEqual(created.category, .back)

        // このまま保存する：編集でき、過去の記録も背中として数え直される
        var toBack = draft(); toBack.category = .back
        XCTAssertEqual(store.updateCustomExerciseAndSave(custom, with: toBack), .updated)
        XCTAssertEqual(try store.bodyParts(on: day, calendar: calendar), [.back])
    }

    /// METs は開いたときの値を丸めずに保つ。改名だけでは 4.25 のまま。書き換えたときだけ入力を読む。
    func testMetsPrecisionIsKeptUnlessEdited() throws {
        var precise = draft(); precise.mets = 4.25
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(precise))
        let shown = MetsInput.text(custom.mets)
        XCTAssertEqual(shown, "4.25")
        XCTAssertEqual(MetsInput.text(6), "6")
        XCTAssertEqual(MetsInput.text(3.1234), "3.1234")
        XCTAssertEqual(MetsInput.resolve(original: 4.25, text: shown, edited: false), 4.25)
        XCTAssertEqual(MetsInput.resolve(original: 4.25, text: "4.3", edited: true), 4.3)
        XCTAssertEqual(MetsInput.resolve(original: 4.25, text: "5,5", edited: true), 5.5)
        XCTAssertNil(MetsInput.resolve(original: 4.25, text: "abc", edited: true))

        // 改名だけで保存しても METs は変わらない
        var rename = CustomExerciseDraft(custom)
        rename.name = "ケーブルクロス（低）"
        rename.mets = MetsInput.resolve(original: custom.mets, text: shown, edited: false) ?? rename.mets
        XCTAssertEqual(store.updateCustomExerciseAndSave(custom, with: rename), .updated)
        XCTAssertEqual(custom.mets, 4.25)
    }

    // MARK: - 再レビュー対応（f2c4c2f）

    private struct CountFailure: Error {}

    /// 記録の件数を読めなかったら、影響なしとは扱わずに保存しない。入力と元のデータはそのままで、再試行できる。
    func testImpactCheckFailureDoesNotSave() throws {
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        let session = store.makeSession()
        _ = try store.addExercise(custom, to: session)
        store.save()

        var change = draft("ケーブルロウ"); change.category = .back
        let failed = store.saveCustomExerciseEdit(custom, with: change, confirmed: false,
                                                  count: { _ in throw CountFailure() })
        XCTAssertEqual(failed, .checkFailed)
        XCTAssertEqual(custom.category, .chest)            // 元のデータはそのまま
        XCTAssertEqual(custom.name, "ケーブルクロス")
        XCTAssertEqual(change.category, .back)             // 入力もそのまま

        // 再試行：読めれば確認を出し、確かめてから保存する（通常の流れ）
        XCTAssertEqual(store.saveCustomExerciseEdit(custom, with: change, confirmed: false),
                       .needsConfirmation([.categoryChangesHistory(from: .chest, to: .back, records: 1)]))
        XCTAssertEqual(custom.category, .chest)
        XCTAssertEqual(store.saveCustomExerciseEdit(custom, with: change, confirmed: true), .saved)
        XCTAssertEqual(custom.category, .back)
        XCTAssertEqual(custom.name, "ケーブルロウ")
    }

    /// 記録がない種目でも、件数を読めなければ「記録なし」とは扱わない（保存しない）。カテゴリーが同じなら確かめる必要がない。
    func testCountFailureIsNotTreatedAsNoRecords() throws {
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        var change = draft(); change.category = .legs
        XCTAssertThrowsError(try store.editImpacts(of: custom, with: change, count: { _ in throw CountFailure() }))
        XCTAssertEqual(store.saveCustomExerciseEdit(custom, with: change, confirmed: false,
                                                    count: { _ in throw CountFailure() }), .checkFailed)
        XCTAssertEqual(custom.category, .chest)

        // 記録がないと読めたときは確認なしで保存できる
        XCTAssertEqual(store.saveCustomExerciseEdit(custom, with: change, confirmed: false), .saved)
        XCTAssertEqual(custom.category, .legs)

        // カテゴリーを変えない編集は件数を読まない（読めなくても保存できる）
        XCTAssertEqual(store.saveCustomExerciseEdit(custom, with: draft("改名", type: .weightReps).withCategory(.legs),
                                                    confirmed: false, count: { _ in throw CountFailure() }), .saved)
        XCTAssertEqual(custom.name, "改名")
    }

    /// 保存しなかった理由はそのまま返す（標準種目・記録方式の固定）。
    func testEditSaveReportsReasons() throws {
        let bench = standard("ベンチプレス")
        XCTAssertEqual(store.saveCustomExerciseEdit(bench, with: CustomExerciseDraft(bench), confirmed: false),
                       .notSaved(.notEditable))
        let custom = try XCTUnwrap(store.createCustomExerciseAndSave(draft()))
        _ = try store.addExercise(custom, to: store.makeSession())
        store.save()
        XCTAssertEqual(store.saveCustomExerciseEdit(custom, with: draft(type: .timeOnly), confirmed: false),
                       .notSaved(.recordTypeLocked))
    }
}

private extension CustomExerciseDraft {
    func withCategory(_ category: BodyPart) -> CustomExerciseDraft {
        var copy = self
        copy.category = category
        return copy
    }
}

