import XCTest
import SwiftData
@testable import FitLog

/// S21 休息期間設定（表示・非表示、日数、並べ替え、ホームへの反映）をテストする（SPEC.md §3 S21）。
final class RestSettingsTests: XCTestCase {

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
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self, BodyPartRestSetting.self,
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

    private func day(_ d: Int, hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))!
    }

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

    /// その部位の種目を1セット完了する（完了日時 at）。
    private func train(_ part: BodyPart, at date: Date) throws {
        let exercise = Exercise(catalogId: "X", name: part.displayName, category: part, tool: .machine,
                                partDetail: "", recordType: .weightReps, mets: 4)
        context.insert(exercise)
        let session = store.makeSession(on: date)
        store.start(session, at: date)
        store.finish(session, at: date.addingTimeInterval(1800))
        let item = try store.addExercise(exercise, to: session)
        try store.fetchSets(of: item)[0].setCompleted(true, at: date)
        store.save()
    }

    // MARK: - 設定の読み込み

    /// 全10部位を表示順で返す。なければ初期値（筋トレ7部位は表示・1日、有酸素・重量上げ・他は非表示）で作り、作り直さない。
    func testRestSettingsDefaults() throws {
        let settings = try store.restSettings()
        XCTAssertEqual(settings.map(\.bodyPart), BodyPart.allCases)
        XCTAssertEqual(settings.filter(\.isVisible).map(\.bodyPart),
                       [.chest, .back, .shoulder, .biceps, .triceps, .legs, .abs])
        XCTAssertTrue(settings.allSatisfy { $0.restDays == 1 })
        _ = try store.restSettings()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BodyPartRestSetting>()), 10)
    }

    /// 足りない部位だけを末尾に足す（既存の並びと値はそのまま）。
    func testMissingPartsAreAppended() throws {
        context.insert(BodyPartRestSetting(bodyPart: .legs, restDays: 3, isVisible: true, order: 0))
        context.insert(BodyPartRestSetting(bodyPart: .chest, restDays: 2, isVisible: false, order: 1))
        store.save()
        let settings = try store.restSettings()
        XCTAssertEqual(settings.count, 10)
        XCTAssertEqual(settings.prefix(2).map(\.bodyPart), [.legs, .chest])
        XCTAssertEqual(settings[0].restDays, 3)
        XCTAssertFalse(settings[1].isVisible)
        XCTAssertEqual(Set(settings.map(\.bodyPart)), Set(BodyPart.allCases))
    }

    // MARK: - 日数・表示・並べ替え

    /// 日数は1〜30日。範囲外は保存しない。表示・非表示を切り替えられる。
    func testRestDaysAndVisibility() throws {
        let chest = try XCTUnwrap(store.restSettings().first { $0.bodyPart == .chest })
        XCTAssertTrue(store.setRestDaysAndSave(chest, days: 3))
        XCTAssertEqual(chest.restDays, 3)
        XCTAssertFalse(store.setRestDaysAndSave(chest, days: 0))
        XCTAssertFalse(store.setRestDaysAndSave(chest, days: 31))
        XCTAssertEqual(chest.restDays, 3)
        XCTAssertTrue(store.setRestVisibleAndSave(chest, visible: false))
        XCTAssertFalse(chest.isVisible)
        XCTAssertEqual(RestSettingsRule.chip(restDays: 3, isVisible: true), "3日")
        XCTAssertEqual(RestSettingsRule.chip(restDays: 3, isVisible: false), "非表示")
        XCTAssertEqual(RestSettingsRule.dayOptions.first, 1)
        XCTAssertEqual(RestSettingsRule.dayOptions.last, 30)
    }

    /// 並べ替えは List の onMove と同じ指定。表示順を0から振り直して保存する。
    func testMoveSettings() throws {
        XCTAssertEqual(RestSettingsRule.moved(["a", "b", "c", "d"], from: [0], to: 3), ["b", "c", "a", "d"])
        XCTAssertEqual(RestSettingsRule.moved(["a", "b", "c", "d"], from: [3], to: 0), ["d", "a", "b", "c"])
        XCTAssertEqual(RestSettingsRule.moved(["a", "b", "c", "d"], from: [0, 2], to: 4), ["b", "d", "a", "c"])
        XCTAssertEqual(RestSettingsRule.moved(["a", "b"], from: [0], to: 9), ["a", "b"])

        let settings = try store.restSettings()
        XCTAssertTrue(store.moveRestSettingsAndSave(settings, from: [5], to: 0))   // 脚を先頭へ
        let reloaded = try store.restSettings()
        XCTAssertEqual(reloaded.first?.bodyPart, .legs)
        XCTAssertEqual(reloaded.map(\.order), Array(0..<10))
    }

    /// 保存に失敗したら元の値・元の順に戻す。
    func testSaveFailureRestores() throws {
        let settings = try store.restSettings()
        let chest = settings[0]
        XCTAssertFalse(failingSecondSave().setRestDaysAndSave(chest, days: 5))
        XCTAssertEqual(chest.restDays, 1)
        XCTAssertFalse(failingSecondSave().setRestVisibleAndSave(chest, visible: false))
        XCTAssertTrue(chest.isVisible)
        XCTAssertFalse(failingSecondSave().moveRestSettingsAndSave(settings, from: [5], to: 0))
        XCTAssertEqual(settings.map(\.order), Array(0..<10))
    }

    // MARK: - ホームへの反映（休息リングの確定仕様は変えない）

    /// ホームの休息リングは、表示にした部位だけを設定の表示順で出し、設定日数で状態を決める。
    func testSettingsAreReflectedOnHomeRings() throws {
        let settings = try store.restSettings()
        try train(.chest, at: day(10, hour: 18))          // 12/10 に完了 → 12/11 は1日目
        let chest = try XCTUnwrap(settings.first { $0.bodyPart == .chest })
        let back = try XCTUnwrap(settings.first { $0.bodyPart == .back })
        let cardio = try XCTUnwrap(settings.first { $0.bodyPart == .cardio })

        XCTAssertTrue(store.setRestDaysAndSave(chest, days: 3))
        XCTAssertTrue(store.setRestVisibleAndSave(back, visible: false))
        XCTAssertTrue(store.setRestVisibleAndSave(cardio, visible: true))
        XCTAssertTrue(store.moveRestSettingsAndSave(try store.restSettings(), from: [7], to: 0))   // 有酸素を先頭へ

        let rings = try store.restRings(today: day(11), calendar: calendar)
        XCTAssertEqual(rings.map(\.part), [.cardio, .chest, .shoulder, .biceps, .triceps, .legs, .abs])
        let chestRing = try XCTUnwrap(rings.first { $0.part == .chest })
        XCTAssertEqual(chestRing.restDays, 3)
        XCTAssertEqual(chestRing.label, "あと2日")        // 確定仕様: 1日目・休息3日 → あと2日
        XCTAssertEqual(rings.first?.label, "記録なし")
        // 3日目で目標達成、4日目で超過1日（確定仕様のまま）
        XCTAssertEqual(try store.restRings(today: day(13), calendar: calendar).first { $0.part == .chest }?.label, "目標達成")
        XCTAssertEqual(try store.restRings(today: day(14), calendar: calendar).first { $0.part == .chest }?.label, "超過1日")
    }
}
