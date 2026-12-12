import XCTest
import SwiftData
@testable import FitLog

/// S18 マイページ（プロフィール・目標設定とホームへの反映）をテストする（SPEC.md §3 S18）。
final class ProfileTests: XCTestCase {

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
            for: WorkoutSession.self, UserProfile.self, GoalSettings.self,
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

    // MARK: - 入力の検証・表示

    /// 身長・目標体重は範囲内で小数第1位まで、週の時間は1〜6000分の整数だけ。巨大な数・非有限値・指数は読まない。
    func testProfileInputValidation() {
        XCTAssertEqual(ProfileInput.height("172"), 172)
        XCTAssertEqual(ProfileInput.height(" 172.5 "), 172.5)
        for bad in ["172.55", "99", "251", "abc", "1e2", "inf", "nan", "", "99999999999999999999", "-170"] {
            XCTAssertNil(ProfileInput.height(bad), bad)
        }
        XCTAssertEqual(ProfileInput.targetWeight("65,5"), 65.5)
        XCTAssertNil(ProfileInput.targetWeight("19.9"))
        XCTAssertNil(ProfileInput.targetWeight("300.1"))
        XCTAssertEqual(ProfileInput.weeklyMinutes("180"), 180)
        for bad in ["0", "6001", "12.5", "99999999999", "１８０", "-30", ""] {
            XCTAssertNil(ProfileInput.weeklyMinutes(bad), bad)
        }
    }

    /// 表示：未設定、単位付きの値、週の時間は時間と分。
    func testProfileText() {
        XCTAssertEqual(ProfileText.height(nil), "未設定")
        XCTAssertEqual(ProfileText.height(172.5), "172.5 cm")
        XCTAssertEqual(ProfileText.height(172), "172 cm")
        XCTAssertEqual(ProfileText.targetWeight(65), "65 kg")
        XCTAssertEqual(ProfileText.weeklyMinutes(nil), "未設定")
        XCTAssertEqual(ProfileText.weeklyMinutes(210), "3時間30分")
        XCTAssertEqual(ProfileText.weeklyMinutes(120), "2時間")
        XCTAssertEqual(ProfileText.weeklyMinutes(45), "45分")
        XCTAssertEqual(ActivityLevel.allCases.map { ProfileText.description(of: $0) }.count, 3)
    }

    // MARK: - 保存

    /// プロフィールがなければ既定値で作る。各項目を保存でき、範囲外は保存せず、nil で未設定に戻せる。
    func testProfileSetters() throws {
        let profile = try store.profile()
        XCTAssertNil(profile.heightCm)
        XCTAssertTrue(store.setHeightAndSave(172.5))
        XCTAssertEqual(profile.heightCm, 172.5)
        XCTAssertFalse(store.setHeightAndSave(400))
        XCTAssertFalse(store.setHeightAndSave(.nan))
        XCTAssertEqual(profile.heightCm, 172.5)
        XCTAssertTrue(store.setHeightAndSave(nil))
        XCTAssertNil(profile.heightCm)

        XCTAssertTrue(store.setActivityLevelAndSave(.active))
        XCTAssertTrue(store.setTrainingHistoryAndSave(.threeYearsOrMore))
        XCTAssertTrue(store.setPurposeAndSave(.health))
        XCTAssertEqual(profile.activityLevel, .active)
        XCTAssertEqual(profile.trainingHistory, .threeYearsOrMore)
        XCTAssertEqual(profile.purpose, .health)
        // 1件だけ（作り直さない）
        XCTAssertEqual(try store.profile().id, profile.id)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<UserProfile>()), 1)
    }

    /// 目標体重と週のトレーニング時間。範囲外は保存しない。
    func testGoalSetters() throws {
        let goals = try store.goalSettings()
        XCTAssertTrue(store.setTargetWeightAndSave(65.5))
        XCTAssertEqual(goals.targetWeightKg, 65.5)
        XCTAssertFalse(store.setTargetWeightAndSave(10))
        XCTAssertTrue(store.setWeeklyTargetMinutesAndSave(180))
        XCTAssertEqual(goals.weeklyTargetMinutes, 180)
        XCTAssertFalse(store.setWeeklyTargetMinutesAndSave(0))
        XCTAssertFalse(store.setWeeklyTargetMinutesAndSave(7000))
        XCTAssertEqual(goals.weeklyTargetMinutes, 180)
        XCTAssertTrue(store.setWeeklyTargetMinutesAndSave(nil))
        XCTAssertNil(goals.weeklyTargetMinutes)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GoalSettings>()), 1)
    }

    /// 保存に失敗したら元の値に戻す。
    func testSaveFailureRestoresValues() throws {
        XCTAssertTrue(store.setWeeklyTargetMinutesAndSave(120))
        XCTAssertTrue(store.setActivityLevelAndSave(.normal))
        XCTAssertFalse(failingSecondSave().setWeeklyTargetMinutesAndSave(300))
        XCTAssertEqual(try store.goalSettings().weeklyTargetMinutes, 120)
        XCTAssertFalse(failingSecondSave().setActivityLevelAndSave(.sedentary))
        XCTAssertEqual(try store.profile().activityLevel, .normal)
    }

    // MARK: - ホームへの反映

    /// 週のトレーニング時間を設定すると、ホームの「今週のトレーニング目標」の目標比に反映される。未設定なら「目標の--%」。
    func testWeeklyTargetIsReflectedOnHome() throws {
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 18))!
        let session = store.makeSession(on: day)
        store.start(session, at: day)
        store.finish(session, at: day.addingTimeInterval(90 * 60))
        store.save()

        var summary = try store.weeklySummary(containing: day, calendar: calendar)
        XCTAssertNil(summary.targetMinutes)
        XCTAssertEqual(HomeText.percentLabel(summary), "目標の--%")

        XCTAssertTrue(store.setWeeklyTargetMinutesAndSave(180))
        summary = try store.weeklySummary(containing: day, calendar: calendar)
        XCTAssertEqual(summary.targetMinutes, 180)
        XCTAssertEqual(summary.totalMinutes, 90)
        XCTAssertEqual(HomeText.percentLabel(summary), "目標の50%")

        XCTAssertTrue(store.setWeeklyTargetMinutesAndSave(nil))
        summary = try store.weeklySummary(containing: day, calendar: calendar)
        XCTAssertEqual(HomeText.percentLabel(summary), "目標の--%")
    }
}
