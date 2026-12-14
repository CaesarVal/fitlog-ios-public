import XCTest
import SwiftData
import UserNotifications
@testable import FitLog

/// 休憩タイマーの拡大表示・調整・スキップ・手動開始・アラーム音・設定をテストする（SPEC.md §8）。
final class RestTimerPanelTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: WorkoutStore!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: NotificationSetting.self,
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

    private let start = Date(timeIntervalSince1970: 2_000_000)

    /// 予約を記録するだけの通知センター。
    @MainActor
    private final class FakeCenter: NotificationScheduling {
        var added: [UNNotificationRequest] = []
        var removed: [String] = []
        nonisolated func requestAuthorization() async -> Bool { true }
        nonisolated func add(_ request: UNNotificationRequest) async throws { await record(request) }
        private func record(_ request: UNNotificationRequest) { added.append(request) }
        nonisolated func removePending(identifiers: [String]) {
            MainActor.assumeIsolated { removed.append(contentsOf: identifiers) }
        }
        var pendingIds: [String] { added.map(\.identifier).filter { !removed.contains($0) } }
        nonisolated func pendingIdentifiers() async -> [String] { await currentPending() }
        private func currentPending() -> [String] { pendingIds }
    }

    /// 鳴った音量を記録するアラーム。待つ時間はそのぶん時計を進める（実際には待たない）。
    @MainActor
    private final class AlarmProbe {
        var clock: Date
        var active = true
        var played: [Float] = []
        /// 目覚めが遅れる秒数（バックグラウンドから戻ったときなど）。
        var lateBy: TimeInterval = 0
        init(clock: Date) { self.clock = clock }

        func make() -> RestAlarm {
            RestAlarm(now: { [unowned self] in MainActor.assumeIsolated { self.clock } },
                      isActive: { [unowned self] in self.active },
                      play: { [unowned self] in self.played.append($0) },
                      sleep: { [unowned self] seconds in await self.advance(seconds) })
        }

        private func advance(_ seconds: TimeInterval) { clock = clock.addingTimeInterval(seconds + lateBy) }
    }

    @MainActor
    private func makeController(center: FakeCenter, probe: AlarmProbe) -> RestTimerController {
        let start = self.start
        return RestTimerController(notifier: RestNotifier(center: center, now: { start }),
                                   alarm: probe.make(), now: { start })
    }

    @MainActor
    private func settle(_ controller: RestTimerController) async {
        _ = await controller.lastSchedule?.value
    }

    private func interval(_ request: UNNotificationRequest?) -> TimeInterval? {
        (request?.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval
    }

    // MARK: - タイマー

    /// ±10秒は今回の休憩だけ。残りは 0 未満にならず、0 で休憩が終わる。止まっていれば何もしない。
    func testRestTimerAdjust() {
        let timer = RestTimer()
        XCTAssertNil(timer.adjust(by: 10, now: start))
        XCTAssertNil(timer.endDate)

        timer.start(seconds: 60, now: start)
        XCTAssertEqual(timer.adjust(by: 10, now: start), 70)
        XCTAssertEqual(timer.adjust(by: -10, now: start), 60)
        XCTAssertEqual(timer.adjust(by: -100, now: start), 0)
        XCTAssertFalse(timer.isRunning(now: start))
        // 終わったあとは増やせない（手動で始め直す）
        XCTAssertEqual(timer.adjust(by: 10, now: start), 0)
    }

    // MARK: - 操作と予約

    /// セットの完了で始め、終了時刻に通知とアラーム音を1回ずつ予約する。自動拡大は初期オフ。
    @MainActor
    func testStartSchedulesNotificationAndAlarm() async {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        XCTAssertFalse(controller.start(seconds: 90, exerciseName: "カール"))
        XCTAssertEqual(controller.timer.remaining(now: start), 90)
        await settle(controller)
        XCTAssertEqual(center.pendingIds.count, 1)
        XCTAssertEqual(interval(center.added.last), 90)
        XCTAssertNotNil(center.added.last?.content.sound)
        await controller.alarmTaskForTesting?.value
        XCTAssertEqual(probe.played, [0.8])
    }

    /// ±10秒で終了時刻が変わったら、通知を予約し直す（前の予約は残さない）。種目の休憩時間は変えない。
    @MainActor
    func testAdjustReschedules() async {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        controller.start(seconds: 60, exerciseName: nil)
        await settle(controller)
        controller.adjust(by: 10)
        XCTAssertEqual(controller.timer.remaining(now: start), 70)
        await settle(controller)
        XCTAssertEqual(center.pendingIds.count, 1)
        XCTAssertEqual(interval(center.added.last), 70)
        // 手動で始める秒数（最後に始めた休憩時間）は変えない
        XCTAssertEqual(controller.manualSeconds, 60)
    }

    /// スキップと、0 まで減らしたときは、休憩だけを終えて通知とアラーム音を取り消す。
    @MainActor
    func testSkipAndAdjustToZeroCancel() async {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        controller.start(seconds: 60, exerciseName: nil)
        controller.skip()
        await settle(controller)
        XCTAssertNil(controller.timer.endDate)
        XCTAssertTrue(center.pendingIds.isEmpty)
        await controller.alarmTaskForTesting?.value
        XCTAssertTrue(probe.played.isEmpty)

        controller.start(seconds: 20, exerciseName: nil)
        controller.adjust(by: -30)
        await settle(controller)
        XCTAssertEqual(controller.timer.remaining(now: start), 0)
        XCTAssertTrue(center.pendingIds.isEmpty)
        await controller.alarmTaskForTesting?.value
        XCTAssertTrue(probe.played.isEmpty)
    }

    /// 休憩時間 0 の種目では始めない（前の休憩も終える）。
    @MainActor
    func testZeroRestDoesNotStart() async {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        controller.start(seconds: 60, exerciseName: nil)
        XCTAssertFalse(controller.start(seconds: 0, exerciseName: nil))
        await settle(controller)
        XCTAssertNil(controller.timer.endDate)
        XCTAssertTrue(center.pendingIds.isEmpty)
    }

    /// 休憩していないときは、手動の秒数（初期60秒・最後に始めた休憩時間）を ±10秒して始められる。
    @MainActor
    func testManualStart() async {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        XCTAssertEqual(controller.manualSeconds, 60)
        controller.adjustManual(by: -100)
        XCTAssertEqual(controller.manualSeconds, 0)
        controller.startManual()
        XCTAssertNil(controller.timer.endDate)

        controller.adjustManual(by: 10)
        controller.adjustManual(by: 10)
        controller.startManual()
        XCTAssertEqual(controller.timer.remaining(now: start), 20)
        await settle(controller)
        XCTAssertEqual(interval(center.added.last), 20)

        controller.start(seconds: 120, exerciseName: nil)
        XCTAssertEqual(controller.manualSeconds, 120)
        controller.adjustManual(by: 99_999)
        XCTAssertEqual(controller.manualSeconds, RestTimerController.maxManualSeconds)
    }

    /// 設定の「自動で拡大」がオンなら、休憩が始まったときに拡大表示を開く。
    @MainActor
    func testAutoExpand() {
        let controller = makeController(center: FakeCenter(), probe: AlarmProbe(clock: start))
        var settings = RestTimerSettings.default
        settings.autoExpand = true
        controller.apply(settings: settings, notificationsEnabled: true)
        XCTAssertTrue(controller.start(seconds: 60, exerciseName: nil))
        XCTAssertFalse(controller.start(seconds: 0, exerciseName: nil))
    }

    /// アラーム音オフなら、アプリ内の音を鳴らさず、通知も音なし。通知設定オフなら通知はなく、アラーム音だけ。
    @MainActor
    func testSoundAndNotificationSettings() async {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        var settings = RestTimerSettings.default
        settings.alarmSoundEnabled = false
        controller.apply(settings: settings, notificationsEnabled: true)
        controller.start(seconds: 30, exerciseName: nil)
        await settle(controller)
        XCTAssertNil(center.added.last?.content.sound)
        await controller.alarmTaskForTesting?.value
        XCTAssertTrue(probe.played.isEmpty)

        let center2 = FakeCenter(), probe2 = AlarmProbe(clock: start)
        let controller2 = makeController(center: center2, probe: probe2)
        var loud = RestTimerSettings.default
        loud.volume = 0.5
        controller2.apply(settings: loud, notificationsEnabled: false)
        controller2.start(seconds: 30, exerciseName: nil)
        await settle(controller2)
        XCTAssertTrue(center2.added.isEmpty)
        await controller2.alarmTaskForTesting?.value
        XCTAssertEqual(probe2.played, [0.5])
    }

    // MARK: - アラーム音（二重に鳴らさない）

    /// アプリが前面でないとき・終了時刻から遅れて目覚めたときは鳴らさない（通知の音に任せる）。取り消せば鳴らさない。
    @MainActor
    func testAlarmOnlyInForegroundOnTime() async {
        let background = AlarmProbe(clock: start)
        background.active = false
        let alarm1 = background.make()
        alarm1.schedule(until: start.addingTimeInterval(30), enabled: true, volume: 1)
        await alarm1.lastTask?.value
        XCTAssertTrue(background.played.isEmpty)

        let late = AlarmProbe(clock: start)
        late.lateBy = 5
        let alarm2 = late.make()
        alarm2.schedule(until: start.addingTimeInterval(30), enabled: true, volume: 1)
        await alarm2.lastTask?.value
        XCTAssertTrue(late.played.isEmpty)

        let cancelled = AlarmProbe(clock: start)
        let alarm3 = cancelled.make()
        alarm3.schedule(until: start.addingTimeInterval(30), enabled: true, volume: 1)
        alarm3.cancel()
        await alarm3.lastTask?.value
        XCTAssertTrue(cancelled.played.isEmpty)

        let onTime = AlarmProbe(clock: start)
        let alarm4 = onTime.make()
        alarm4.schedule(until: start.addingTimeInterval(30), enabled: true, volume: 2)
        await alarm4.lastTask?.value
        XCTAssertEqual(onTime.played, [1])   // 音量は 0〜1 に収める
    }

    /// アプリを開いている間の休憩通知は音なしのバナー（音はアプリのアラームが鳴らす）。ほかの通知は音あり。
    func testForegroundRestNotificationIsSilent() {
        let rest = ForegroundNotificationDelegate.presentationOptions(for: "\(RestNotifier.identifierPrefix)-abc")
        XCTAssertTrue(rest.contains(.banner))
        XCTAssertFalse(rest.contains(.sound))
        XCTAssertTrue(ForegroundNotificationDelegate.presentationOptions(for: "other").contains(.sound))
        XCTAssertNil(RestNotifier.content(exerciseName: nil, sound: false).sound)
        XCTAssertNotNil(RestNotifier.content(exerciseName: nil).sound)
    }

    /// アラーム音はその場で作る WAV（外部の音源は使わない）。
    func testBeepSoundIsWav() {
        let data = BeepSound.wav(sampleRate: 8_000)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: data[8..<12], as: UTF8.self), "WAVE")
        XCTAssertGreaterThan(data.count, 44)
        XCTAssertEqual((data.count - 44) % 2, 0)
    }

    // MARK: - 表示

    func testPanelState() {
        let running = RestPanelState(remaining: 45, manualSeconds: 60)
        XCTAssertTrue(running.isRunning)
        XCTAssertEqual(running.displaySeconds, 45)
        XCTAssertEqual(running.statusText, "休憩中")

        let finished = RestPanelState(remaining: 0, manualSeconds: 60)
        XCTAssertFalse(finished.isRunning)
        XCTAssertEqual(finished.displaySeconds, 60)
        XCTAssertEqual(finished.statusText, "休憩終了")

        XCTAssertEqual(RestPanelState(remaining: nil, manualSeconds: 90).statusText, "休憩していません")
    }

    // MARK: - 設定

    /// 初期値: 自動拡大オフ・アラーム音オン・音量0.8。保存して読み直せる。音量は 0〜1 に収める。通知設定は変えない。
    func testSettingsDefaultsAndSave() throws {
        XCTAssertEqual(try store.restTimerSettings(), .default)
        let next = RestTimerSettings(autoExpand: true, alarmSoundEnabled: false, volume: 1.5)
        XCTAssertTrue(store.saveRestTimerSettings(next))
        XCTAssertEqual(try store.restTimerSettings(), RestTimerSettings(autoExpand: true, alarmSoundEnabled: false, volume: 1))
        XCTAssertTrue(store.restTimerNotificationEnabled())
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<NotificationSetting>()), 1)
    }

    /// アラーム音を一度も設定していない以前からの利用者は、通知設定のオン／オフに従う（通知を切っていれば鳴らさない）。
    func testLegacyAlarmFollowsNotificationSetting() throws {
        XCTAssertTrue(store.setRestTimerNotificationAndSave(false))
        XCTAssertNil(try store.notificationSetting().restAlarmSoundEnabled)
        XCTAssertFalse(try store.restTimerSettings().alarmSoundEnabled)
        // 自分でオンにすれば、通知設定に関係なく鳴らす
        var on = try store.restTimerSettings()
        on.alarmSoundEnabled = true
        XCTAssertTrue(store.saveRestTimerSettings(on))
        XCTAssertTrue(try store.restTimerSettings().alarmSoundEnabled)
        XCTAssertFalse(store.restTimerNotificationEnabled())
    }

    /// 保存に失敗したら元に戻す。
    func testSettingsSaveFailureReverts() throws {
        _ = try store.notificationSetting()
        var failing = store!
        failing.saveHandler = { throw CocoaError(.fileWriteUnknown) }
        XCTAssertFalse(failing.saveRestTimerSettings(RestTimerSettings(autoExpand: true, alarmSoundEnabled: false, volume: 0.1)))
        XCTAssertEqual(try store.restTimerSettings(), .default)
    }
}
