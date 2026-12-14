import SwiftUI
import SwiftData

/// 休憩タイマーの拡大表示（SPEC.md §8。実施中の下部バーの休憩タイマーをタップして開く）。
/// - 下部バーと同じタイマー（同じ終了時刻）を見る。閉じても休憩は続く
/// - 休憩中: 大きな残り時間、−10秒／＋10秒（今回の休憩だけ）、スキップ
/// - 休憩していないとき: 手動で始める秒数を −10秒／＋10秒で決めて「開始」
/// - 左上の歯車から「休憩タイマーの設定」を開く
struct RestTimerPanel: View {
    let controller: RestTimerController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(now: context.date)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("休憩タイマー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        RestTimerSettingsView(controller: controller)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("休憩タイマーの設定")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    private func content(now: Date) -> some View {
        let state = RestPanelState(remaining: controller.timer.remaining(now: now), manualSeconds: controller.manualSeconds)
        return VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text(state.statusText)
                    .font(.subheadline.bold())
                    .foregroundStyle(state.isRunning ? Theme.accentText : Theme.subtext)
                if state.isRunning, let name = controller.exerciseName {
                    Text(name)
                        .font(.subheadline)
                        .foregroundStyle(Theme.subtext)
                        .lineLimit(1)
                }
            }

            Text(TimeFormat.minutesSeconds(state.displaySeconds))
                .font(.system(size: 72, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.text)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .accessibilityLabel(Text(state.accessibilityLabel))

            HStack(spacing: 16) {
                adjustButton(title: "−10秒", seconds: -10, running: state.isRunning)
                adjustButton(title: "＋10秒", seconds: 10, running: state.isRunning)
            }

            if state.isRunning {
                Button {
                    controller.skip()
                } label: {
                    Text("スキップ")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(Theme.text)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.subtext.opacity(0.4)))
                }
            } else {
                Button {
                    controller.startManual()
                } label: {
                    Text("開始")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(Theme.onPrimary)
                        .background(controller.manualSeconds > 0 ? Theme.primary : Theme.subtext,
                                    in: RoundedRectangle(cornerRadius: 14))
                }
                .disabled(controller.manualSeconds <= 0)
            }
        }
        .padding(24)
    }

    private func adjustButton(title: String, seconds: Int, running: Bool) -> some View {
        Button {
            if running {
                controller.adjust(by: seconds)
            } else {
                controller.adjustManual(by: seconds)
            }
        } label: {
            Text(title)
                .font(.title3.bold().monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(Theme.text)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel(seconds < 0 ? "10秒減らす" : "10秒増やす")
    }
}

/// 拡大表示の表示内容（テストのため View から分けた）。
struct RestPanelState: Equatable {
    /// 残り秒数。nil は休憩を始めていない（または終えた・スキップした）。
    let remaining: Int?
    let manualSeconds: Int

    var isRunning: Bool { (remaining ?? 0) > 0 }
    /// 休憩中は残り時間、そうでなければ手動で始める秒数。
    var displaySeconds: Int { isRunning ? (remaining ?? 0) : manualSeconds }
    var accessibilityLabel: String {
        let time = TimeFormat.minutesSeconds(displaySeconds)
        return isRunning ? "残り \(time)" : "休憩時間 \(time)"
    }
    var statusText: String {
        if isRunning { return "休憩中" }
        return remaining == 0 ? "休憩終了" : "休憩していません"
    }
}

/// 休憩タイマーの設定（拡大表示の歯車から）。変えるとすぐ保存し、休憩中なら予約し直す。
/// 通知のオン／オフは S23 通知設定のまま（ここでは変えない）。
struct RestTimerSettingsView: View {
    let controller: RestTimerController
    @Environment(\.modelContext) private var modelContext
    @State private var settings: RestTimerSettings = .default
    @State private var volume: Double = RestTimerSettings.default.volume
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var saveFailed = false

    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        Group {
            if loadFailed {
                LoadFailedView(retry: reload)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        Toggle("セット完了時に自動で拡大", isOn: Binding(
                            get: { settings.autoExpand },
                            set: { var next = settings; next.autoExpand = $0; save(next) }
                        ))
                    } footer: {
                        Text("オンにすると、セットを完了して休憩が始まったときに、この大きな表示が開きます。")
                    }
                    Section {
                        Toggle("アラーム音", isOn: Binding(
                            get: { settings.alarmSoundEnabled },
                            set: { var next = settings; next.alarmSoundEnabled = $0; save(next) }
                        ))
                        HStack(spacing: 12) {
                            Image(systemName: "speaker.fill")
                                .foregroundStyle(Theme.subtext)
                            Slider(value: $volume, in: 0...1, onEditingChanged: { editing in
                                guard !editing else { return }
                                var next = settings
                                next.volume = volume
                                save(next)
                            })
                            .accessibilityLabel("アラーム音の音量")
                            Image(systemName: "speaker.wave.3.fill")
                                .foregroundStyle(Theme.subtext)
                        }
                        .disabled(!settings.alarmSoundEnabled)
                        Button("音を確かめる") { RestAlarm.playBeep(volume: Float(volume)) }
                            .disabled(!settings.alarmSoundEnabled)
                    } footer: {
                        Text("音量は、アプリを開いているときに鳴る音に使います。アプリを閉じているときは通知の音が鳴り、その音量は端末の設定に従います。消音モードのときは鳴りません。")
                    }
                }
                .themedListBackground()
                .disabled(!loaded)
            }
        }
        .background(Theme.background)
        .navigationTitle("休憩タイマーの設定")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
    }

    private func save(_ next: RestTimerSettings) {
        guard store.saveRestTimerSettings(next) else {
            volume = settings.volume
            saveFailed = true
            return
        }
        settings = next
        controller.apply(settings: next, notificationsEnabled: store.restTimerNotificationEnabled())
    }

    private func reload() {
        do {
            settings = try store.restTimerSettings()
            volume = settings.volume
            loaded = true
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }
}
