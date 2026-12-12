import XCTest
import SwiftData
import UserNotifications
@testable import FitLog

/// S10 種目詳細・S11 種目メニュー・休憩タイマー通知をテストする（SPEC.md §3 S10・S11、§8）。
final class ExerciseDetailTests: XCTestCase {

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
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self, NotificationSetting.self,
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

    private func exercise(_ name: String, rest: Int = 60) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: .triceps, tool: .machine,
                            partDetail: "上腕三頭筋", recordType: .weightReps, mets: 4.5, defaultRestSec: rest)
        context.insert(item)
        return item
    }

    /// sets は（重量, 回数, 完了）。
    @discardableResult
    private func record(_ master: Exercise, on date: Date, _ sets: [(Double, Int, Bool)],
                        status: SessionStatus = .completed) throws -> WorkoutExercise {
        let session = store.makeSession(on: date)
        if status != .planned { store.start(session, at: date) }
        if status == .completed { store.finish(session, at: date.addingTimeInterval(1800)) }
        let item = try store.addExercise(master, to: session)
        let first = try store.fetchSets(of: item)[0]
        first.weightKg = sets[0].0; first.reps = sets[0].1; first.isCompleted = sets[0].2
        for (weight, reps, done) in sets.dropFirst() {
            let set = try store.addSet(to: item)
            set.weightKg = weight; set.reps = reps; set.isCompleted = done
        }
        store.save()
        return item
    }

    // MARK: - S10 記録

    /// 最高記録は完了セットだけから。SPEC の例（35kg×15回 → 最大RM 48.125、最大ボリューム 525）。日は古い順。
    func testExerciseStatsBestRecords() throws {
        let press = exercise("プレスダウン")
        try record(press, on: day(9), [(35, 15, true), (40, 8, true), (60, 10, false)])
        try record(press, on: day(5), [(30, 12, true)])
        try record(press, on: day(11), [(50, 10, true)], status: .inProgress)   // 実施中は入れない

        let stats = try store.exerciseStats(exerciseId: press.id)
        XCTAssertEqual(stats.days.count, 2)
        XCTAssertEqual(stats.days.map { calendar.component(.day, from: $0.date) }, [5, 9])
        XCTAssertEqual(stats.bestRM, 48.125, accuracy: 0.0001)
        XCTAssertEqual(stats.bestWeight, 40)
        XCTAssertEqual(stats.bestSetVolume, 525)
        XCTAssertEqual(stats.days[1].volumeKg, 35 * 15 + 40 * 8)
        XCTAssertEqual(ExerciseText.kg(48.125), "48.13")
        XCTAssertEqual(ExerciseText.kg(35), "35")
        XCTAssertEqual(ExerciseText.kg(57.5), "57.5")
    }

    /// 右軸（最大ボリューム）は最大RMの目盛りへ縮めて描き、目盛りの文字は元の値に戻す。
    func testChartScale() throws {
        let press = exercise("プレスダウン")
        try record(press, on: day(9), [(35, 15, true)])
        let scale = ExerciseChartScale(days: try store.exerciseStats(exerciseId: press.id).days)
        XCTAssertEqual(scale.toLeft(525), 48.125, accuracy: 0.0001)
        XCTAssertEqual(scale.toRight(48.125), 525, accuracy: 0.0001)
    }

    // MARK: - S10 設定

    /// データを移行すると、その種目の記録がすべて移行先の種目の記録になる。
    func testMigrateRecords() throws {
        let from = exercise("プレスダウン"), to = exercise("ケーブルプレスダウン")
        try record(from, on: day(5), [(30, 12, true)])
        try record(from, on: day(9), [(35, 15, true)])
        XCTAssertEqual(store.migrateRecordsAndSave(from: from, to: to), 2)
        XCTAssertTrue(try store.exerciseStats(exerciseId: from.id).days.isEmpty)
        XCTAssertEqual(try store.exerciseStats(exerciseId: to.id).days.count, 2)
        XCTAssertNil(store.migrateRecordsAndSave(from: to, to: to))
    }

    /// 非表示にしても過去の記録は残る。お気に入りは切り替わる。
    func testHideAndFavorite() throws {
        let press = exercise("プレスダウン")
        try record(press, on: day(9), [(35, 15, true)])
        XCTAssertTrue(store.toggleFavoriteAndSave(press))
        XCTAssertTrue(press.isFavorite)
        XCTAssertTrue(store.hideAndSave(press))
        XCTAssertTrue(press.isHidden)
        XCTAssertEqual(try store.exerciseStats(exerciseId: press.id).days.count, 1)
        XCTAssertTrue(MenuFilter.apply([press], search: "", category: nil, favoritesOnly: false).isEmpty)
    }

    // MARK: - S11

    /// 休憩時間の変更と、メニュー交換（セットは残し、休憩時間は新しい種目の初期値）。
    func testRestAndReplace() throws {
        let press = exercise("プレスダウン", rest: 60), curl = exercise("カール", rest: 120)
        let item = try record(press, on: day(12), [(35, 15, false)], status: .planned)
        XCTAssertTrue(store.setRestAndSave(item, seconds: 90))
        XCTAssertEqual(item.restSec, 90)
        XCTAssertTrue(store.replaceExerciseAndSave(item, with: curl))
        XCTAssertEqual(item.exerciseId, curl.id)
        XCTAssertEqual(item.restSec, 120)
        XCTAssertEqual(try store.fetchSets(of: item).map(\.weightKg), [35])
        XCTAssertEqual(RestOptions.seconds.first, 0)
        XCTAssertEqual(RestOptions.seconds.last, 300)
    }

    /// スーパーセット：組を作る・相手の組に加わる・外す（1件だけ残れば組を解く）。
    func testSuperset() throws {
        let a = exercise("A"), b = exercise("B"), c = exercise("C")
        let session = store.makeSession(on: day(12))
        let ia = try store.addExercise(a, to: session)
        let ib = try store.addExercise(b, to: session)
        let ic = try store.addExercise(c, to: session)
        store.save()

        XCTAssertTrue(store.addSupersetAndSave(ia, with: ib))
        XCTAssertNotNil(ia.supersetGroupId)
        XCTAssertEqual(ia.supersetGroupId, ib.supersetGroupId)
        XCTAssertTrue(store.addSupersetAndSave(ic, with: ib))
        XCTAssertEqual(ic.supersetGroupId, ia.supersetGroupId)

        XCTAssertTrue(store.removeSupersetAndSave(ic))
        XCTAssertNil(ic.supersetGroupId)
        XCTAssertNotNil(ia.supersetGroupId)
        XCTAssertTrue(store.removeSupersetAndSave(ia))
        XCTAssertNil(ia.supersetGroupId)
        XCTAssertNil(ib.supersetGroupId)   // 1件だけになったので組を解く

        let other = store.makeSession(on: day(13))
        let id = try store.addExercise(a, to: other)
        XCTAssertFalse(store.addSupersetAndSave(id, with: ib))   // 別のトレーニングとは組めない
    }

    /// 保存に失敗したら変更を取り消す。
    func testRestSaveFailureRollsBack() throws {
        let press = exercise("プレスダウン", rest: 60)
        let item = try record(press, on: day(12), [(35, 15, false)], status: .planned)
        var failing = store!
        var calls = 0
        failing.saveHandler = {
            calls += 1
            if calls == 2 { throw CocoaError(.fileWriteUnknown) }
            try self.context.save()
        }
        XCTAssertFalse(failing.setRestAndSave(item, seconds: 120))
        XCTAssertEqual(item.restSec, 60)
    }

    // MARK: - 休憩タイマー通知

    private final class FakeCenter: NotificationScheduling {
        var authorized = true
        var added: [UNNotificationRequest] = []
        var removed: [[String]] = []
        func requestAuthorization() async -> Bool { authorized }
        func add(_ request: UNNotificationRequest) async throws { added.append(request) }
        func removePending(identifiers: [String]) { removed.append(identifiers) }
    }

    /// 休憩の秒数後に1件だけ予約する。予約の前に前の予約を取り消す。
    func testRestNotificationSchedules() async {
        let center = FakeCenter()
        let notifier = RestNotifier(center: center)
        let ok = await notifier.schedule(seconds: 90, exerciseName: "プレスダウン", enabled: true)
        XCTAssertTrue(ok)
        XCTAssertEqual(center.removed, [[RestNotifier.identifier]])
        XCTAssertEqual(center.added.count, 1)
        let request = center.added[0]
        XCTAssertEqual(request.identifier, RestNotifier.identifier)
        XCTAssertEqual((request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval, 90)
        XCTAssertEqual(request.content.title, "休憩終了")
        XCTAssertEqual(request.content.body, "プレスダウンの次のセットを始めましょう。")
    }

    /// 設定オフ・0秒・許可なしでは予約しない（前の予約は取り消す）。
    func testRestNotificationSkips() async {
        let center = FakeCenter()
        let notifier = RestNotifier(center: center)
        let off = await notifier.schedule(seconds: 60, exerciseName: nil, enabled: false)
        let zero = await notifier.schedule(seconds: 0, exerciseName: nil, enabled: true)
        center.authorized = false
        let denied = await notifier.schedule(seconds: 60, exerciseName: nil, enabled: true)
        XCTAssertFalse(off); XCTAssertFalse(zero); XCTAssertFalse(denied)
        XCTAssertTrue(center.added.isEmpty)
        XCTAssertEqual(center.removed.count, 3)
        notifier.cancel()
        XCTAssertEqual(center.removed.count, 4)
    }

    /// 通知の設定（S23）。設定がなければオン。
    func testNotificationSettingDefault() throws {
        XCTAssertTrue(store.restTimerNotificationEnabled())
        context.insert(NotificationSetting(restTimerEnabled: false))
        store.save()
        XCTAssertFalse(store.restTimerNotificationEnabled())
    }
}
