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
        var vibrations = 0
        /// 目覚めが遅れる秒数（バックグラウンドから戻ったときなど）。
        var lateBy: TimeInterval = 0
        init(clock: Date) { self.clock = clock }

        func make() -> RestAlarm {
            // テストが終わったあとに残った予約が動いても落ちないよう、強く参照する
            RestAlarm(now: { MainActor.assumeIsolated { self.clock } },
                      isActive: { self.active },
                      play: { self.played.append($0) },
                      vibrate: { self.vibrations += 1 },
                      sleep: { seconds in await self.advance(seconds) })
        }

        private func advance(_ seconds: TimeInterval) { clock = clock.addingTimeInterval(seconds + lateBy) }
    }

    @MainActor
    private final class LiveActivityProbe: RestCountdownLiveDisplaying {
        var deadlines: [Date?] = []
        func setEndDate(_ date: Date?) { deadlines.append(date) }
    }

    @MainActor
    private func makeController(center: FakeCenter, probe: AlarmProbe,
                                activity: LiveActivityProbe? = nil) -> RestTimerController {
        let start = self.start
        return RestTimerController(notifier: RestNotifier(center: center, now: { start }),
                                   alarm: probe.make(), liveActivity: activity ?? LiveActivityProbe(),
                                   now: { start })
    }

    @MainActor
    func testLiveActivityFollowsRestTimerStartAdjustmentAndStop() {
        let activity = LiveActivityProbe()
        let controller = makeController(center: FakeCenter(), probe: AlarmProbe(clock: start), activity: activity)
        controller.start(seconds: 60, exerciseName: nil)
        controller.adjust(by: 10)
        controller.skip()
        controller.start(seconds: 10, exerciseName: nil)
        controller.adjust(by: -10)
        XCTAssertEqual(activity.deadlines, [
            start.addingTimeInterval(60), start.addingTimeInterval(70), nil,
            start.addingTimeInterval(10), nil,
        ])
    }

    @MainActor
    func testSettingRestWheelUpdatesOnlyTheSelectedTimerAndCancelsAtZero() async {
        let center = FakeCenter(), activity = LiveActivityProbe()
        let controller = makeController(center: center, probe: AlarmProbe(clock: start), activity: activity)
        controller.setManualSeconds(75)
        XCTAssertEqual(controller.manualSeconds, 75)
        XCTAssertNil(controller.timer.endDate)
        XCTAssertTrue(activity.deadlines.isEmpty)

        controller.startManual()
        let original = start.addingTimeInterval(75)
        let changed = start.addingTimeInterval(95)
        controller.setRemainingSeconds(95, forDeadline: original)
        await settle(controller)
        XCTAssertEqual(controller.timer.endDate, changed)
        XCTAssertEqual(controller.manualSeconds, 75)
        XCTAssertEqual(activity.deadlines, [original, changed])
        XCTAssertEqual(interval(center.added.last), 95)

        controller.setRemainingSeconds(20, forDeadline: original)
        XCTAssertEqual(controller.timer.endDate, changed)
        controller.setRemainingSeconds(0, forDeadline: changed)
        XCTAssertEqual(controller.timer.remaining(now: start), 0)
        XCTAssertEqual(activity.deadlines, [original, changed, nil])
        XCTAssertTrue(center.pendingIds.isEmpty)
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
        XCTAssertEqual(probe.vibrations, 1)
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
        XCTAssertEqual(probe.vibrations, 1)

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
        XCTAssertEqual(probe2.vibrations, 1)
    }

    // MARK: - アラーム音（二重に鳴らさない）

    /// アプリが前面でないとき・終了時刻から遅れて目覚めたときは鳴らさない（通知の音に任せる）。取り消せば鳴らさない。
    @MainActor
    func testAlarmOnlyInForegroundOnTime() async {
        let background = AlarmProbe(clock: start)
        background.active = false
        let alarm1 = background.make()
        alarm1.schedule(until: start.addingTimeInterval(30), soundEnabled: true, volume: 1)
        await alarm1.lastTask?.value
        XCTAssertTrue(background.played.isEmpty)
        XCTAssertEqual(background.vibrations, 0)

        let late = AlarmProbe(clock: start)
        late.lateBy = 5
        let alarm2 = late.make()
        alarm2.schedule(until: start.addingTimeInterval(30), soundEnabled: true, volume: 1)
        await alarm2.lastTask?.value
        XCTAssertTrue(late.played.isEmpty)
        XCTAssertEqual(late.vibrations, 0)

        let cancelled = AlarmProbe(clock: start)
        let alarm3 = cancelled.make()
        alarm3.schedule(until: start.addingTimeInterval(30), soundEnabled: true, volume: 1)
        alarm3.cancel()
        await alarm3.lastTask?.value
        XCTAssertTrue(cancelled.played.isEmpty)
        XCTAssertEqual(cancelled.vibrations, 0)

        let onTime = AlarmProbe(clock: start)
        let alarm4 = onTime.make()
        alarm4.schedule(until: start.addingTimeInterval(30), soundEnabled: true, volume: 2)
        await alarm4.lastTask?.value
        XCTAssertEqual(onTime.played, [1])   // 音量は 0〜1 に収める
        XCTAssertEqual(onTime.vibrations, 1)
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

    // MARK: - レビュー対応: 終了時にバックグラウンドだったら戻っても鳴らさない

    /// 境界: 終了時刻にバックグラウンドなら（すぐ戻っても）鳴らさない。終了前に戻っていれば鳴らす。
    @MainActor
    func testBackgroundAtEndBoundaries() {
        let alarm = AlarmProbe(clock: start).make()
        let end = start.addingTimeInterval(30)
        XCTAssertFalse(alarm.wasInBackground(at: end))                    // 一度も裏に行っていない
        alarm.noteDidEnterBackground(at: start.addingTimeInterval(10))
        XCTAssertTrue(alarm.wasInBackground(at: end))                     // 裏のまま終了
        alarm.noteWillEnterForeground(at: end.addingTimeInterval(0.3))
        XCTAssertTrue(alarm.wasInBackground(at: end))                     // 終了後すぐ戻った
        alarm.noteDidEnterBackground(at: start.addingTimeInterval(10))
        alarm.noteWillEnterForeground(at: end.addingTimeInterval(-0.1))
        XCTAssertFalse(alarm.wasInBackground(at: end))                    // 終了の直前に戻った
        alarm.noteDidEnterBackground(at: end)
        XCTAssertTrue(alarm.wasInBackground(at: end))                     // ちょうど終了時刻に裏へ
        alarm.noteDidEnterBackground(at: end.addingTimeInterval(0.1))
        XCTAssertFalse(alarm.wasInBackground(at: end))                    // 終了のあとで裏へ
    }

    /// 終了時刻に裏にいて、終了の 0.5 秒後（1.5 秒以内）に戻って目覚めても鳴らさない（通知の音と重ねない）。
    @MainActor
    func testQuickReturnAfterBackgroundEndDoesNotRing() async {
        let probe = AlarmProbe(clock: start)
        probe.lateBy = 0.5
        let alarm = probe.make()
        alarm.schedule(until: start.addingTimeInterval(30), soundEnabled: true, volume: 1)
        alarm.noteDidEnterBackground(at: start.addingTimeInterval(20))
        alarm.noteWillEnterForeground(at: start.addingTimeInterval(30.3))
        await alarm.lastTask?.value
        XCTAssertTrue(probe.played.isEmpty)
        XCTAssertEqual(probe.vibrations, 0)
    }

    /// 終了前に前面へ戻っていれば、終了時刻に鳴らす。
    @MainActor
    func testReturnBeforeEndRings() async {
        let probe = AlarmProbe(clock: start)
        let alarm = probe.make()
        alarm.schedule(until: start.addingTimeInterval(30), soundEnabled: true, volume: 1)
        alarm.noteDidEnterBackground(at: start.addingTimeInterval(10))
        alarm.noteWillEnterForeground(at: start.addingTimeInterval(29.9))
        await alarm.lastTask?.value
        XCTAssertEqual(probe.played, [1])
        XCTAssertEqual(probe.vibrations, 1)
    }

    // MARK: - レビュー対応: 設定は下書きで編集し、「設定」で一括保存

    /// 下書きを変えても「設定」を押すまで、保存・休憩中の予約・音の設定は変わらない。破棄すれば何も残らない。
    @MainActor
    func testDraftDoesNotChangeAnythingUntilCommit() async throws {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        controller.apply(settings: try store.restTimerSettings(), notificationsEnabled: true)
        controller.start(seconds: 30, exerciseName: nil)
        await settle(controller)
        let requests = center.added.count

        var draft = RestTimerSettingsDraft(try store.restTimerSettings())
        draft.value.autoExpand = true
        draft.value.alarmSoundEnabled = false
        draft.value.volume = 0.2
        XCTAssertTrue(draft.hasChanges)
        // キャンセル・×・スワイプ（下書きを捨てる）: 何も変わらない
        XCTAssertEqual(try store.restTimerSettings(), .default)
        XCTAssertEqual(controller.settings, .default)
        XCTAssertEqual(center.added.count, requests)

        // 「設定」: 一括で保存し、休憩中の予約に反映する（通知は音なしで予約し直す）
        XCTAssertTrue(store.commitRestTimerSettings(draft, to: controller))
        await settle(controller)
        XCTAssertEqual(try store.restTimerSettings(), draft.value)
        XCTAssertEqual(controller.settings, draft.value)
        XCTAssertGreaterThan(center.added.count, requests)
        XCTAssertNil(center.added.last?.content.sound)
        // 通知設定（S23）は変えない
        XCTAssertTrue(store.restTimerNotificationEnabled())
    }

    /// 保存に失敗したら、予約も設定も変えない。
    @MainActor
    func testCommitFailureChangesNothing() async throws {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        controller.apply(settings: try store.restTimerSettings(), notificationsEnabled: true)
        controller.start(seconds: 30, exerciseName: nil)
        await settle(controller)
        let requests = center.added.count
        var failing = store!
        failing.saveHandler = { throw CocoaError(.fileWriteUnknown) }
        var draft = RestTimerSettingsDraft(.default)
        draft.value.alarmSoundEnabled = false
        XCTAssertFalse(failing.commitRestTimerSettings(draft, to: controller))
        XCTAssertEqual(controller.settings, .default)
        XCTAssertEqual(center.added.count, requests)
        XCTAssertEqual(try store.restTimerSettings(), .default)
    }

    /// 開いたときの値と同じなら変更なし。
    func testDraftHasChanges() {
        var draft = RestTimerSettingsDraft(.default)
        XCTAssertFalse(draft.hasChanges)
        draft.value.volume = 0.3
        XCTAssertTrue(draft.hasChanges)
        draft.value.volume = RestTimerSettings.default.volume
        XCTAssertFalse(draft.hasChanges)
    }

    // MARK: - 表示の残り時間（開始時は設定の秒数ちょうど）

    /// 2分の休憩は 02:00 で始まり、1秒後に 01:59。描き直しの時刻が開始より古くても 02:01 にしない。
    func testDisplayStartsAtFullDurationEvenWithStaleDrawTime() {
        let timer = RestTimer()
        timer.start(seconds: 120, now: start)
        let stale = start.addingTimeInterval(-0.6)
        // 以前の計算（古い描き直し時刻をそのまま使う）では 121 秒 = 02:01 になっていた
        XCTAssertEqual(timer.remaining(now: stale), 121)
        XCTAssertEqual(timer.displayRemaining(drawnAt: stale, now: stale), 120)
        XCTAssertEqual(TimeFormat.minutesSeconds(timer.displayRemaining(drawnAt: stale, now: stale) ?? -1), "02:00")
        XCTAssertEqual(timer.displayRemaining(drawnAt: start, now: start), 120)
        XCTAssertEqual(timer.displayRemaining(drawnAt: start.addingTimeInterval(0.5), now: start.addingTimeInterval(0.5)), 120)
        XCTAssertEqual(TimeFormat.minutesSeconds(timer.displayRemaining(drawnAt: start.addingTimeInterval(1), now: start.addingTimeInterval(1)) ?? -1), "01:59")
        // 描き直し時刻が古くても、実際の今の時刻が進んでいればそちらで数える
        XCTAssertEqual(timer.displayRemaining(drawnAt: stale, now: start.addingTimeInterval(1)), 119)
        // 終了時刻そのものは開始＋120秒のまま（通知・音の時刻は変えない）
        XCTAssertEqual(timer.endDate, start.addingTimeInterval(120))
    }

    /// 0 秒の境目: 満了の直前までは 1、満了で 0。止めたら nil。
    func testDisplayZeroBoundary() {
        let timer = RestTimer()
        timer.start(seconds: 120, now: start)
        let almost = start.addingTimeInterval(119.999)
        XCTAssertEqual(timer.displayRemaining(drawnAt: almost, now: almost), 1)
        let end = start.addingTimeInterval(120)
        XCTAssertEqual(timer.displayRemaining(drawnAt: end, now: end), 0)
        let after = start.addingTimeInterval(125)
        XCTAssertEqual(timer.displayRemaining(drawnAt: after, now: after), 0)
        timer.stop()
        XCTAssertNil(timer.displayRemaining(drawnAt: after, now: after))
    }

    /// ±10秒の直後に古い描き直し時刻で多く見せない。＋10秒は設定の秒数を超えて延ばせる。
    func testDisplayAfterAdjust() {
        let timer = RestTimer()
        timer.start(seconds: 120, now: start)
        let tap = start.addingTimeInterval(50)
        timer.adjust(by: 10, now: tap)
        XCTAssertEqual(timer.endDate, start.addingTimeInterval(130))
        let stale = tap.addingTimeInterval(-0.8)
        XCTAssertEqual(timer.displayRemaining(drawnAt: stale, now: stale), 80)
        timer.adjust(by: -10, now: tap)
        XCTAssertEqual(timer.displayRemaining(drawnAt: stale, now: stale), 70)

        // 開始直後に＋10秒すると、設定（120秒）を超えて 130 秒になる
        let extended = RestTimer()
        extended.start(seconds: 120, now: start)
        extended.adjust(by: 10, now: start)
        XCTAssertEqual(extended.displayRemaining(drawnAt: start.addingTimeInterval(-0.5), now: start), 130)
        XCTAssertEqual(TimeFormat.minutesSeconds(130), "02:10")
    }

    /// セット完了・手動開始・次のセットでの始め直し: どれも始めた秒数ちょうどから表示し、通知はその秒数後。
    @MainActor
    func testDisplayOnSetCompletionManualStartAndNextSet() async {
        let center = FakeCenter(), probe = AlarmProbe(clock: start)
        let controller = makeController(center: center, probe: probe)
        controller.apply(settings: .default, notificationsEnabled: true)
        let stale = start.addingTimeInterval(-0.6)

        // セット完了（120秒）
        controller.start(seconds: 120, exerciseName: "A")
        await settle(controller)
        XCTAssertEqual(controller.timer.displayRemaining(drawnAt: stale, now: stale), 120)
        XCTAssertEqual(interval(center.added.last), 120)

        // 次のセットで始め直し（90秒）
        controller.start(seconds: 90, exerciseName: "A")
        await settle(controller)
        XCTAssertEqual(controller.timer.displayRemaining(drawnAt: stale, now: stale), 90)
        XCTAssertEqual(interval(center.added.last), 90)

        // 手動開始（最後の秒数 90 秒）
        controller.skip()
        controller.startManual()
        await settle(controller)
        XCTAssertEqual(controller.timer.displayRemaining(drawnAt: stale, now: stale), 90)
        XCTAssertEqual(RestPanelState(remaining: controller.timer.displayRemaining(drawnAt: stale, now: stale),
                                      manualSeconds: controller.manualSeconds).displaySeconds, 90)
        XCTAssertEqual(interval(center.added.last), 90)
    }

    // MARK: - 2026-12-15 レビュー対応（PR #34 をもとにした4点）

    /// テストで進められる時計。
    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    @MainActor
    private func makeController(center: FakeCenter, clock: Clock, activity: LiveActivityProbe) -> RestTimerController {
        RestTimerController(notifier: RestNotifier(center: center, now: { clock.now }),
                            alarm: AlarmProbe(clock: clock.now).make(), liveActivity: activity,
                            now: { clock.now })
    }

    /// 1. 自動で休憩を始めるのは、実施中のトレーニングでセットを完了したときだけ。
    func testRestStartsOnlyWhenCompletingInProgressWorkout() {
        XCTAssertTrue(RestStartRule.startsRest(sessionStatus: .inProgress, setCompleted: true))
        XCTAssertFalse(RestStartRule.startsRest(sessionStatus: .inProgress, setCompleted: false))
        XCTAssertFalse(RestStartRule.startsRest(sessionStatus: .completed, setCompleted: true))
        XCTAssertFalse(RestStartRule.startsRest(sessionStatus: .planned, setCompleted: true))
    }

    /// 1. ほかの記録（終了済み・開始前）を終了・削除しても、実施中のトレーニングの休憩は止めない。
    @MainActor
    func testOtherRecordDoesNotStopCurrentRest() async {
        let center = FakeCenter(), activity = LiveActivityProbe()
        let controller = makeController(center: center, probe: AlarmProbe(clock: start), activity: activity)
        let active = UUID(), past = UUID()
        controller.start(seconds: 90, exerciseName: nil, sessionId: active)
        await settle(controller)
        controller.stop(ifSessionId: past)
        XCTAssertEqual(controller.timer.endDate, start.addingTimeInterval(90))
        XCTAssertEqual(controller.sessionId, active)
        XCTAssertEqual(center.pendingIds.count, 1)
        XCTAssertEqual(activity.deadlines, [start.addingTimeInterval(90)])

        controller.stop(ifSessionId: active)
        XCTAssertNil(controller.timer.endDate)
        XCTAssertNil(controller.sessionId)
        XCTAssertTrue(center.pendingIds.isEmpty)
        XCTAssertEqual(activity.deadlines.last, .some(nil))
    }

    /// 2. 記録画面を離れて戻っても同じ休憩。再表示で設定を読み直すだけなら、タイマーも通知も変えない（二重に予約しない）。
    @MainActor
    func testReopeningScreenKeepsSameRestWithoutRescheduling() async {
        let center = FakeCenter(), activity = LiveActivityProbe()
        let controller = makeController(center: center, probe: AlarmProbe(clock: start), activity: activity)
        let session = UUID()
        controller.apply(settings: .default, notificationsEnabled: true)
        controller.start(seconds: 120, exerciseName: "カール", sessionId: session)
        await settle(controller)
        let deadline = controller.timer.endDate

        // 画面を開き直す（onAppear で設定を読み直す）
        controller.apply(settings: .default, notificationsEnabled: true)
        controller.apply(settings: .default, notificationsEnabled: true)
        await settle(controller)
        XCTAssertEqual(controller.timer.endDate, deadline)
        XCTAssertEqual(center.added.count, 1)
        XCTAssertEqual(center.pendingIds.count, 1)
        XCTAssertEqual(activity.deadlines, [deadline])
        XCTAssertTrue(controller.belongs(to: session))
        XCTAssertFalse(controller.belongs(to: UUID()))

        // 設定が本当に変わったときだけ、同じ終了時刻で予約し直す（予約は1件のまま）
        var quiet = RestTimerSettings.default
        quiet.alarmSoundEnabled = false
        controller.apply(settings: quiet, notificationsEnabled: true)
        await settle(controller)
        XCTAssertEqual(controller.timer.endDate, deadline)
        XCTAssertEqual(center.pendingIds.count, 1)
        XCTAssertEqual(interval(center.added.last), 120)
        XCTAssertEqual(activity.deadlines, [deadline, deadline])
    }

    /// 2. 休憩を始めていないときは、どの記録画面からも手動で始められ、始めた画面のトレーニングのものになる。
    @MainActor
    func testManualStartBelongsToItsWorkout() {
        let controller = makeController(center: FakeCenter(), probe: AlarmProbe(clock: start))
        let session = UUID()
        XCTAssertTrue(controller.belongs(to: session))
        controller.startManual(sessionId: session)
        XCTAssertEqual(controller.sessionId, session)
        XCTAssertFalse(controller.belongs(to: UUID()))
    }

    /// 3. ホイールを開いている間に休憩が終わったら、「設定」でも再開しない（.ended）。終了時刻も予約も変えない。
    @MainActor
    func testWheelAfterRestEndedDoesNotRestart() async {
        let center = FakeCenter(), activity = LiveActivityProbe(), clock = Clock(start)
        let controller = makeController(center: center, clock: clock, activity: activity)
        controller.start(seconds: 60, exerciseName: nil)
        await settle(controller)
        let opened = controller.wheelStart(drawnAt: clock.now)
        XCTAssertEqual(opened.seconds, 60)
        let deadline = try! XCTUnwrap(opened.deadline)

        clock.now = start.addingTimeInterval(61)   // ホイールを開いたまま休憩が終わる
        XCTAssertFalse(controller.isRunning(deadline: deadline))
        XCTAssertEqual(controller.setRemainingSeconds(30, forDeadline: deadline), .ended)
        await settle(controller)
        XCTAssertEqual(controller.timer.endDate, deadline)
        XCTAssertEqual(controller.timer.remaining(now: clock.now), 0)
        XCTAssertEqual(center.added.count, 1)
        XCTAssertEqual(activity.deadlines, [deadline])
        XCTAssertEqual(DurationApplyResult.restEnded,
                       .failed(title: "休憩が終了しました",
                               message: "選んだ時間はそのままです。終了した休憩は再開しません。×で閉じて、必要なら拡大表示の「開始」から始めてください。"))

        // 別の休憩に替わっていた場合も、前の休憩の編集は反映しない
        controller.start(seconds: 45, exerciseName: nil)
        XCTAssertEqual(controller.setRemainingSeconds(10, forDeadline: deadline), .ended)
        XCTAssertEqual(controller.timer.endDate, clock.now.addingTimeInterval(45))
        // 続いている休憩なら反映する
        let current = try! XCTUnwrap(controller.timer.endDate)
        XCTAssertEqual(controller.setRemainingSeconds(10, forDeadline: current), .applied)
        XCTAssertEqual(controller.timer.remaining(now: clock.now), 10)
    }

    /// 4. 2分の休憩は、下部バー・拡大表示・ホイールの開始値のどれも 02:00（120秒）から。終了時刻は開始＋120秒のまま。
    @MainActor
    func testTwoMinuteRestStartsAt0200Everywhere() async {
        let center = FakeCenter(), clock = Clock(start)
        let controller = makeController(center: center, clock: clock, activity: LiveActivityProbe())
        controller.start(seconds: 120, exerciseName: nil)
        await settle(controller)
        XCTAssertEqual(interval(center.added.last), 120)   // 通知は開始＋120秒（表示の修正でずらさない）
        let stale = start.addingTimeInterval(-0.6)   // 描き直しの時刻が開始より少し前
        let bar = controller.timer.displayRemaining(drawnAt: stale, now: clock.now)
        let panel = RestPanelState(remaining: controller.timer.displayRemaining(drawnAt: stale, now: clock.now),
                                   manualSeconds: controller.manualSeconds)
        XCTAssertEqual(bar.map(TimeFormat.minutesSeconds), "02:00")
        XCTAssertEqual(TimeFormat.minutesSeconds(panel.displaySeconds), "02:00")
        XCTAssertEqual(controller.wheelStart(drawnAt: stale).seconds, 120)
        clock.now = start.addingTimeInterval(1)
        XCTAssertEqual(controller.timer.displayRemaining(drawnAt: clock.now, now: clock.now).map(TimeFormat.minutesSeconds), "01:59")
        XCTAssertEqual(controller.timer.endDate, start.addingTimeInterval(120))
    }

    // MARK: - 記録全体の削除と休憩（SessionEditorView の右上メニュー）

    private struct SaveFailure: Error {}

    /// 記録全体を削除できたら、その記録の休憩を止める。削除後のモデルは読まず、画面が持つ sessionId で止める。
    @MainActor
    func testDeletingSessionStopsItsRestUsingKeptId() async throws {
        let records = try ModelContainer(
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let recordStore = WorkoutStore(context: ModelContext(records))
        let session = recordStore.makeSession(on: start)
        XCTAssertTrue(recordStore.save())
        let sessionId = session.id

        let center = FakeCenter(), activity = LiveActivityProbe()
        let controller = makeController(center: center, probe: AlarmProbe(clock: start), activity: activity)
        controller.start(seconds: 90, exerciseName: nil, sessionId: sessionId)
        await settle(controller)

        XCTAssertTrue(recordStore.deleteSessionAndStopRest(session, sessionId: sessionId, rest: controller))
        XCTAssertNil(recordStore.session(id: sessionId))
        XCTAssertNil(controller.timer.endDate)
        XCTAssertNil(controller.sessionId)
        XCTAssertTrue(center.pendingIds.isEmpty)
        XCTAssertEqual(activity.deadlines.last, .some(nil))
    }

    /// 削除の保存に失敗したら、休憩は止めない（記録も残る）。
    @MainActor
    func testFailedSessionDeleteKeepsRest() async throws {
        let records = try ModelContainer(
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let recordContext = ModelContext(records)
        let recordStore = WorkoutStore(context: recordContext)
        let failing = WorkoutStore(context: recordContext, saveHandler: { throw SaveFailure() })
        let session = recordStore.makeSession(on: start)
        XCTAssertTrue(recordStore.save())
        let sessionId = session.id

        let center = FakeCenter()
        let controller = makeController(center: center, probe: AlarmProbe(clock: start))
        controller.start(seconds: 90, exerciseName: nil, sessionId: sessionId)
        await settle(controller)

        XCTAssertFalse(failing.deleteSessionAndStopRest(session, sessionId: sessionId, rest: controller))
        XCTAssertNotNil(recordStore.session(id: sessionId))
        XCTAssertEqual(controller.timer.endDate, start.addingTimeInterval(90))
        XCTAssertEqual(controller.sessionId, sessionId)
        XCTAssertEqual(center.pendingIds.count, 1)
    }

    /// 別の記録を削除しても、実施中の記録の休憩は止めない。
    @MainActor
    func testDeletingOtherSessionKeepsActiveRest() async throws {
        let records = try ModelContainer(
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let recordStore = WorkoutStore(context: ModelContext(records))
        let active = recordStore.makeSession(on: start)
        let other = recordStore.makeSession(on: start.addingTimeInterval(-86_400))
        XCTAssertTrue(recordStore.save())
        let activeId = active.id, otherId = other.id

        let center = FakeCenter()
        let controller = makeController(center: center, probe: AlarmProbe(clock: start))
        controller.start(seconds: 90, exerciseName: nil, sessionId: activeId)
        await settle(controller)

        XCTAssertTrue(recordStore.deleteSessionAndStopRest(other, sessionId: otherId, rest: controller))
        XCTAssertNil(recordStore.session(id: otherId))
        XCTAssertNotNil(recordStore.session(id: activeId))
        XCTAssertEqual(controller.timer.endDate, start.addingTimeInterval(90))
        XCTAssertEqual(controller.sessionId, activeId)
        XCTAssertEqual(center.pendingIds.count, 1)
    }
}
