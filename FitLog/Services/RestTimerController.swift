import Foundation
import AVFoundation
import UIKit
import Observation
import SwiftData

/// 休憩タイマーの設定（SPEC.md §8。拡大表示の歯車から開く「休憩タイマーの設定」）。
struct RestTimerSettings: Equatable {
    /// セット完了で休憩が始まったら、休憩タイマーを大きく表示する（初期オフ）。
    var autoExpand: Bool
    /// 休憩終了のアラーム音。
    var alarmSoundEnabled: Bool
    /// アプリを開いているときに鳴らすアラーム音の音量（0〜1）。通知の音量は iOS が決めるので、ここでは変えない。
    var volume: Double

    static let `default` = RestTimerSettings(autoExpand: false, alarmSoundEnabled: true, volume: 0.8)
    /// 設定を読めなかったとき（鳴らさない・拡大しない）。
    static let unreadable = RestTimerSettings(autoExpand: false, alarmSoundEnabled: false, volume: 0.8)

    /// 音量を 0〜1 に収める。
    static func clampVolume(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : RestTimerSettings.default.volume
    }
}

/// 「休憩タイマーの設定」の下書き。シートの中だけで変え、「設定」を押すまで保存も予約の変更もしない。
struct RestTimerSettingsDraft: Equatable {
    /// シートを開いたときの設定。
    let original: RestTimerSettings
    /// 編集中の値。
    var value: RestTimerSettings

    init(_ settings: RestTimerSettings) {
        original = settings
        value = settings
    }

    var hasChanges: Bool { value != original }
}

extension WorkoutStore {
    /// 休憩タイマーの設定。アラーム音を一度も設定していない（以前からの利用者）なら、通知設定のオン／オフに従う。
    func restTimerSettings() throws -> RestTimerSettings {
        let setting = try notificationSetting()
        return RestTimerSettings(autoExpand: setting.restAutoExpand,
                                 alarmSoundEnabled: setting.restAlarmSoundEnabled ?? setting.restTimerEnabled,
                                 volume: RestTimerSettings.clampVolume(setting.restAlarmVolume))
    }

    /// 下書きを一括で保存し、保存できたら休憩中の予約（通知の音・アラーム音）に反映する。失敗したら何も変えずに false。
    @MainActor
    func commitRestTimerSettings(_ draft: RestTimerSettingsDraft, to controller: RestTimerController) -> Bool {
        guard saveRestTimerSettings(draft.value) else { return false }
        controller.apply(settings: draft.value, notificationsEnabled: restTimerNotificationEnabled())
        return true
    }

    /// 休憩タイマーの設定を保存する。失敗したら元に戻して false。通知設定（restTimerEnabled）は変えない。
    func saveRestTimerSettings(_ value: RestTimerSettings) -> Bool {
        guard let setting = try? notificationSetting() else { return false }
        let old = (setting.restAutoExpand, setting.restAlarmSoundEnabled, setting.restAlarmVolume)
        return performReverting({
            setting.restAutoExpand = value.autoExpand
            setting.restAlarmSoundEnabled = value.alarmSoundEnabled
            setting.restAlarmVolume = RestTimerSettings.clampVolume(value.volume)
        }, revert: {
            setting.restAutoExpand = old.0
            setting.restAlarmSoundEnabled = old.1
            setting.restAlarmVolume = old.2
        })
    }
}

/// アプリを開いているときの休憩終了の振動とアラーム音（iOS の通知とは別）。
/// - 終了時刻に一度だけ鳴らす。取り消し・予約し直しで古い予約は鳴らさない（世代番号）。
/// - アプリが前面でないとき、または終了時刻から遅れて目覚めたとき（バックグラウンドから戻ったなど）は鳴らさない。
///   そのときは通知の音が鳴る（または鳴った）ので、二重にしない。
/// - 終了時刻にアプリがバックグラウンドだったときは、遅れが短くても（すぐに戻っても）鳴らさない。
///   終了時刻より前に前面へ戻っていれば鳴らす。
@MainActor
final class RestAlarm {
    static let shared = RestAlarm()

    private let now: () -> Date
    private let isActive: @MainActor () -> Bool
    private let play: @MainActor (Float) -> Void
    private let vibrate: @MainActor () -> Void
    private let sleep: (TimeInterval) async -> Void
    /// 予約・取り消しのたびに進める。
    private(set) var generation = 0
    /// 直近の予約（テストで終わりを待つため）。
    private(set) var lastTask: Task<Void, Never>?
    /// 直近にバックグラウンドへ入った時刻。
    private(set) var backgroundedAt: Date?
    /// その後に前面へ戻った時刻（まだ戻っていなければ nil）。
    private(set) var foregroundedAt: Date?

    /// 終了時刻からこれ以上遅れて目覚めたら鳴らさない（秒）。
    static let lateTolerance: TimeInterval = 1.5

    init(now: @escaping () -> Date = Date.init,
         isActive: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
         play: @escaping @MainActor (Float) -> Void = { RestAlarm.playBeep(volume: $0) },
         vibrate: @escaping @MainActor () -> Void = { UINotificationFeedbackGenerator().notificationOccurred(.success) },
         sleep: @escaping (TimeInterval) async -> Void = { seconds in
             try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
         }) {
        self.now = now
        self.isActive = isActive
        self.play = play
        self.vibrate = vibrate
        self.sleep = sleep
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteDidEnterBackground() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteWillEnterForeground() }
        }
    }

    /// アプリがバックグラウンドへ入った。
    func noteDidEnterBackground(at date: Date? = nil) {
        backgroundedAt = date ?? now()
        foregroundedAt = nil
    }

    /// アプリが前面へ戻る。
    func noteWillEnterForeground(at date: Date? = nil) {
        guard backgroundedAt != nil else { return }
        foregroundedAt = date ?? now()
    }

    /// 終了時刻にアプリがバックグラウンドだったか（そのときは通知が鳴っているので、戻ってもアプリでは鳴らさない）。
    func wasInBackground(at endDate: Date) -> Bool {
        guard let backgroundedAt, backgroundedAt <= endDate else { return false }
        guard let foregroundedAt else { return true }
        return foregroundedAt > endDate
    }

    /// 終了時刻に振動を予約する。音がオンなら音も鳴らす。終了時刻なし・過ぎているときは予約しない。
    func schedule(until endDate: Date?, soundEnabled: Bool, volume: Double) {
        cancel()
        guard let endDate, endDate > now() else { return }
        let mine = generation
        let level = Float(RestTimerSettings.clampVolume(volume))
        lastTask = Task { [weak self] in
            guard let self else { return }
            await self.sleep(endDate.timeIntervalSince(self.now()))
            guard mine == self.generation else { return }
            guard self.now().timeIntervalSince(endDate) < Self.lateTolerance, self.isActive(),
                  !self.wasInBackground(at: endDate) else { return }
            self.vibrate()
            if soundEnabled { self.play(level) }
        }
    }

    /// 予約を取り消す（スキップ・終了・記録の削除・予約し直し）。
    func cancel() {
        generation += 1
        lastTask?.cancel()
    }

    // MARK: - 音

    private static var player: AVAudioPlayer?

    /// 短いビープ音を、アプリの中だけの音量で鳴らす。端末の音量（システム音量）は変えない。
    /// 他のアプリの音を止めず、消音スイッチにも従う（.ambient）。
    static func playBeep(volume: Float) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)
        guard let beep = try? AVAudioPlayer(data: BeepSound.wav()) else { return }
        beep.volume = min(1, max(0, volume))
        beep.play()
        player = beep
    }
}

/// アラーム音（その場で作る短いビープ。外部の音源は使わない）。
enum BeepSound {
    /// 880Hz の短い音を3回（16bit・モノラル・44.1kHz の WAV）。
    static func wav(sampleRate: Int = 44_100) -> Data {
        var samples: [Int16] = []
        for _ in 0..<3 {
            let tone = Int(Double(sampleRate) * 0.15)
            for i in 0..<tone {
                let t = Double(i) / Double(sampleRate)
                let fade = min(1, Double(min(i, tone - i)) / (Double(sampleRate) * 0.01))
                samples.append(Int16(sin(2 * .pi * 880 * t) * 0.6 * fade * Double(Int16.max)))
            }
            samples.append(contentsOf: Array(repeating: 0, count: Int(Double(sampleRate) * 0.1)))
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(byteCount))
        for sample in samples { append(sample) }
        return data
    }
}

/// 休憩を自動で始めてよいか（SPEC.md §8。2026-12-15 レビュー対応）。
/// 実施中のトレーニングでセットを完了したときだけ。開始前・終了済みの記録の修正では、
/// 完了チェックを付けても付け直しても、今の休憩を開始・上書き・停止しない。
enum RestStartRule {
    static func startsRest(sessionStatus: SessionStatus, setCompleted: Bool) -> Bool {
        sessionStatus == .inProgress && setCompleted
    }
}

/// 休憩中の残り時間をホイールで設定した結果。
enum RestEditResult: Equatable {
    case applied
    /// ホイールを開いている間に休憩が終わった（または別の休憩に替わった）。終わった休憩は再開しない。
    case ended
}

/// 実施中の休憩タイマーの操作をまとめる（SPEC.md §8）。
/// アプリで1つ（`shared`）だけを使い、休憩がどのトレーニングのものか（sessionId）と終了時刻をここで一元管理する。
/// 記録画面を離れて戻っても同じ休憩を表示・操作でき、アプリ内の表示・Dynamic Island・終了通知は同じ終了時刻を見る。
/// 下部バーと拡大表示は同じタイマー（同じ終了時刻）を見る。終了時刻が変わるたびに、通知とアラーム音を予約し直す。
/// - 調整（±10秒）は今回の休憩だけ。種目の休憩時間の設定は変えない。残りは 0 未満にしない
/// - スキップは休憩だけを終える（通知・アラームを取り消す）。総時間とトレーニングは続く
/// - 休憩時間 0（休憩なし）の種目では休憩を始めず、前の休憩の予約も取り消す
@MainActor
@Observable
final class RestTimerController {
    /// アプリで共有の1つ（記録画面を開き直しても同じ休憩を見る）。
    static let shared = RestTimerController()

    let timer = RestTimer()
    /// 休憩が属する実施中のトレーニング。休憩を始めたときに決まり、stop で消える。
    private(set) var sessionId: UUID?
    /// 通知の文面に使う種目名。
    private(set) var exerciseName: String?
    /// 休憩していないときに手動で始める秒数（最後に始めた休憩時間。初期 60秒）。
    private(set) var manualSeconds = 60
    private(set) var settings: RestTimerSettings = .default
    private(set) var notificationsEnabled = true

    @ObservationIgnored private let notifier: RestNotifier
    @ObservationIgnored private let alarm: RestAlarm
    @ObservationIgnored private let liveActivity: any RestCountdownLiveDisplaying
    @ObservationIgnored private let now: () -> Date
    /// 直近の通知の予約（テストで終わりを待つため）。
    @ObservationIgnored private(set) var lastSchedule: Task<Bool, Never>?
    /// 予約し直し・取り消しのたびに進める。通知の予約処理が始まる前に取り消された（スキップなど）ら、その予約はしない。
    @ObservationIgnored private var scheduleGeneration = 0
    /// 直近のアラーム音の予約（テストで終わりを待つため）。
    var alarmTaskForTesting: Task<Void, Never>? { alarm.lastTask }

    /// 手動開始の秒数の上限（99分59秒）。
    static let maxManualSeconds = 5999

    /// notifier・alarm を省くと、アプリで共有の1つを使う（画面を開き直しても前の予約を取り消せる）。
    init(notifier: RestNotifier? = nil, alarm: RestAlarm? = nil,
         liveActivity: (any RestCountdownLiveDisplaying)? = nil, now: @escaping () -> Date = Date.init) {
        self.notifier = notifier ?? .shared
        self.alarm = alarm ?? .shared
        self.liveActivity = liveActivity ?? RestCountdownLiveActivity.shared
        self.now = now
    }

    /// 設定を反映する。値が変わったときだけ、休憩中の通知の音のあり／なしとアラーム音を予約し直す
    /// （記録画面の再表示で読み直すだけなら、予約し直さない＝通知を二重にしない・タイマーを変えない）。
    func apply(settings: RestTimerSettings, notificationsEnabled: Bool) {
        guard settings != self.settings || notificationsEnabled != self.notificationsEnabled else { return }
        self.settings = settings
        self.notificationsEnabled = notificationsEnabled
        if timer.isRunning(now: now()) { reschedule() }
    }

    /// このトレーニングの画面で表示・操作する休憩か（休憩を始めていないときも、その画面から手動で始められる）。
    func belongs(to sessionId: UUID) -> Bool {
        self.sessionId == nil || self.sessionId == sessionId
    }

    /// 休憩を始める（セットの完了・手動開始）。休憩中なら始め直す。
    /// 拡大表示を自動で開くべきなら true（設定の「自動で拡大」がオンで、休憩が始まったとき）。
    @discardableResult
    func start(seconds: Int, exerciseName: String?, sessionId: UUID? = nil) -> Bool {
        guard seconds > 0 else {
            stop()
            return false
        }
        if let sessionId { self.sessionId = sessionId }
        self.exerciseName = exerciseName
        manualSeconds = min(seconds, Self.maxManualSeconds)
        timer.start(seconds: seconds, now: now())
        reschedule()
        return settings.autoExpand
    }

    /// 休憩していないときに、手動の秒数で始める。
    func startManual(sessionId: UUID? = nil) {
        start(seconds: manualSeconds, exerciseName: exerciseName, sessionId: sessionId)
    }

    /// 手動で始める秒数を増減する（0〜99分59秒）。
    func adjustManual(by seconds: Int) {
        setManualSeconds(manualSeconds + seconds)
    }

    /// 次に手動開始する時間だけを設定し、進行中の休憩は変えない。
    func setManualSeconds(_ seconds: Int) {
        manualSeconds = min(Self.maxManualSeconds, max(0, seconds))
    }

    /// ホイールを開いたときの値。休憩中なら画面と同じ残り秒数（02:00 の休憩なら 120）と、その休憩の終了時刻。
    /// 休憩していなければ手動で始める秒数（終了時刻は nil）。
    func wheelStart(drawnAt: Date) -> (seconds: Int, deadline: Date?) {
        if let remaining = timer.displayRemaining(drawnAt: drawnAt, now: now()), remaining > 0 {
            return (remaining, timer.endDate)
        }
        return (manualSeconds, nil)
    }

    /// その終了時刻の休憩が、まだ続いているか。
    func isRunning(deadline: Date) -> Bool {
        timer.endDate == deadline && deadline > now()
    }

    /// 今回の残り時間を設定。編集中に終了・交代した休憩は開始し直さず、.ended を返す。
    @discardableResult
    func setRemainingSeconds(_ seconds: Int, forDeadline deadline: Date) -> RestEditResult {
        let current = now()
        guard timer.endDate == deadline, deadline > current else { return .ended }
        let value = min(TimeFormat.maxSeconds, max(0, seconds))
        timer.start(seconds: value, now: current)
        if value > 0 {
            reschedule()
        } else {
            cancelReminders()
        }
        return .applied
    }

    /// 今回の休憩だけ残り時間を増減する。0 になったら休憩を終える（予約を取り消す）。
    func adjust(by seconds: Int) {
        let current = now()
        guard timer.isRunning(now: current) else { return }
        timer.adjust(by: seconds, now: current)
        if timer.isRunning(now: current) {
            reschedule()
        } else {
            cancelReminders()
        }
    }

    /// 休憩だけを終える（スキップ）。
    func skip() {
        timer.stop()
        cancelReminders()
    }

    /// トレーニングの終了・記録の削除のとき。
    func stop() {
        timer.stop()
        sessionId = nil
        cancelReminders()
    }

    /// そのトレーニングの休憩のときだけ止める（ほかの記録を終了・削除しても、実施中の休憩は止めない）。
    func stop(ifSessionId id: UUID) {
        guard sessionId == id else { return }
        stop()
    }

    private func cancelReminders() {
        scheduleGeneration += 1
        alarm.cancel()
        notifier.cancel()
        liveActivity.setEndDate(nil)
    }

    /// 今の終了時刻で、通知とアラーム音を予約し直す（前の予約は取り消される）。
    private func reschedule() {
        let end = timer.endDate
        liveActivity.setEndDate(end)
        alarm.schedule(until: end, soundEnabled: settings.alarmSoundEnabled, volume: settings.volume)
        let name = exerciseName, enabled = notificationsEnabled, sound = settings.alarmSoundEnabled
        let notifier = notifier
        scheduleGeneration += 1
        let mine = scheduleGeneration
        lastSchedule = Task { [weak self] in
            // 始まる前に取り消し・予約し直しがあれば何もしない（始まったあとの取り消しは RestNotifier が扱う）
            guard let self, mine == self.scheduleGeneration else { return false }
            return await notifier.schedule(until: end, exerciseName: name, enabled: enabled, sound: sound)
        }
    }
}
