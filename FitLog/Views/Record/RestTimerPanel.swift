import SwiftUI
import SwiftData

/// 休憩タイマーの拡大表示（SPEC.md §8。実施中の下部バーの休憩タイマーをタップして開く）。
/// - 下部バーと同じタイマー（同じ終了時刻）を見る。閉じても休憩は続く
/// - 休憩中: 大きな残り時間、−10秒／＋10秒（今回の休憩だけ）、スキップ
/// - 休憩していないとき: 手動で始める秒数を −10秒／＋10秒で決めて「開始」
/// - 左上の歯車から「休憩タイマーの設定」（下部シート）を開く
/// - 中サイズのシートや文字を大きくしたときも操作が切れないよう、中身はスクロールできる
struct RestTimerPanel: View {
    let controller: RestTimerController
    /// この拡大表示を開いた実施中のトレーニング（手動で始めた休憩もこのトレーニングのものにする）。
    let sessionId: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false
    @State private var durationEdit: RestDurationEdit?

    private struct RestDurationEdit: Identifiable {
        let id = UUID()
        let initialSeconds: Int
        let runningDeadline: Date?
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    content(now: context.date)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.background)
            .navigationTitle("休憩タイマー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("休憩タイマーの設定")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
            .sheet(isPresented: $showSettings) {
                RestTimerSettingsSheet(controller: controller)
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $durationEdit) { edit in
                DurationWheelSheet(title: edit.runningDeadline == nil ? "休憩時間" : "残り時間",
                                   initialSeconds: edit.initialSeconds,
                                   maximumSeconds: max(RestTimerController.maxManualSeconds, edit.initialSeconds)) { seconds in
                    guard let deadline = edit.runningDeadline else {
                        controller.setManualSeconds(seconds)
                        return .applied
                    }
                    // 開いている間に休憩が終わっていたら、黙って閉じず・再開もしない（選んだ値は残す）
                    guard controller.isRunning(deadline: deadline) else { return .restEnded }
                    guard seconds != edit.initialSeconds else { return .applied }
                    return controller.setRemainingSeconds(seconds, forDeadline: deadline) == .applied ? .applied : .restEnded
                }
            }
        }
    }

    private func content(now: Date) -> some View {
        let state = RestPanelState(remaining: controller.timer.displayRemaining(drawnAt: now), manualSeconds: controller.manualSeconds)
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

            Button(action: openDurationWheel) {
                VStack(spacing: 2) {
                    Text(TimeFormat.minutesSeconds(state.displaySeconds))
                        .font(.system(size: 72, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.text)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Label("時間を設定", systemImage: "chevron.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.subtext)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(state.accessibilityLabel))
            .accessibilityHint("休憩時間の選択を開きます")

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
                    controller.startManual(sessionId: sessionId)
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

    /// 画面に出ている値（02:00 なら 120 秒）から始める。
    private func openDurationWheel() {
        let start = controller.wheelStart(drawnAt: Date())
        durationEdit = RestDurationEdit(initialSeconds: start.seconds, runningDeadline: start.deadline)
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

/// 休憩タイマーの設定（拡大表示の歯車から開く下部シート）。
/// シートの中の下書きだけを変え、「設定」で一括保存して休憩中の予約に反映する。
/// 「キャンセル」・×・下へのスワイプで閉じたときは、下書きを捨てる（保存も予約の変更もしない）。
/// 「音を確かめる」だけは、その場で下書きの音量で鳴らす（保存はしない）。
/// 通知のオン／オフは S23 通知設定のまま（ここでは変えない）。
struct RestTimerSettingsSheet: View {
    let controller: RestTimerController
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RestTimerSettingsDraft?
    @State private var loadFailed = false
    @State private var saveFailed = false

    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        NavigationStack {
            Group {
                if loadFailed {
                    LoadFailedView(retry: reload)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let draft {
                    form(draft)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.background)
            .navigationTitle("休憩タイマーの設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("閉じる（変更を保存しない）")
                }
            }
            .safeAreaInset(edge: .bottom) { buttons }
        }
        .onAppear { if draft == nil { reload() } }
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("変更はまだ反映していません。もう一度「設定」を押してください。")
        }
    }

    private func form(_ current: RestTimerSettingsDraft) -> some View {
        List {
            Section {
                Toggle("セット完了時に自動で拡大", isOn: binding(\.autoExpand))
            } footer: {
                Text("オンにすると、セットを完了して休憩が始まったときに、休憩タイマーの大きな表示が開きます。")
            }
            Section {
                Toggle("アラーム音", isOn: binding(\.alarmSoundEnabled))
                HStack(spacing: 12) {
                    Image(systemName: "speaker.fill")
                        .foregroundStyle(Theme.subtext)
                    Slider(value: binding(\.volume), in: 0...1)
                        .accessibilityLabel("アラーム音の音量")
                    Image(systemName: "speaker.wave.3.fill")
                        .foregroundStyle(Theme.subtext)
                }
                .disabled(!current.value.alarmSoundEnabled)
                Button("音を確かめる") { RestAlarm.playBeep(volume: Float(current.value.volume)) }
                    .disabled(!current.value.alarmSoundEnabled)
            } footer: {
                Text("音量は、アプリを開いているときに鳴る音に使います。アプリを閉じているときは通知の音が鳴り、その音量は端末の設定に従います（端末の音量は変えません）。消音モードのときは鳴りません。")
            }
        }
        .themedListBackground()
    }

    /// 下部の「キャンセル」「設定」。シートが中サイズでも常に見えるよう、一覧の外に置く。
    private var buttons: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Text("キャンセル")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.text)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.subtext.opacity(0.4)))
            }
            Button(action: commit) {
                Text("設定")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.onPrimary)
                    .background(draft == nil ? Theme.subtext : Theme.primary, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(draft == nil)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Theme.background)
    }

    private func binding<T>(_ keyPath: WritableKeyPath<RestTimerSettings, T>) -> Binding<T> {
        Binding(
            get: { draft?.value[keyPath: keyPath] ?? RestTimerSettings.default[keyPath: keyPath] },
            set: { draft?.value[keyPath: keyPath] = $0 }
        )
    }

    private func commit() {
        guard let draft else { return }
        guard store.commitRestTimerSettings(draft, to: controller) else {
            saveFailed = true
            return
        }
        dismiss()
    }

    private func reload() {
        do {
            draft = RestTimerSettingsDraft(try store.restTimerSettings())
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }
}
