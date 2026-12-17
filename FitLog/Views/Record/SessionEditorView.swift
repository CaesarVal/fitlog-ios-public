import SwiftUI
import SwiftData

/// S08 トレーニング編集（開始前）／S09 実施中（SPEC.md §3 S08・S09）。
/// セッションの状態で下部バーが変わる。予定 = 「トレーニングを開始する」、
/// 実施中 = 休憩タイマー｜総時間｜終了。
struct SessionEditorView: View {
    let sessionId: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigator.self) private var navigator
    @Query private var sessions: [WorkoutSession]
    @Query(sort: \WorkoutExercise.order) private var allItems: [WorkoutExercise]
    /// 休憩タイマー（アプリで1つ。下部バー・拡大表示・Dynamic Island・通知が同じ終了時刻を見る）。
    /// 画面を離れて戻っても同じ休憩のまま（再表示ではリセットしない）。
    private var rest: RestTimerController { RestTimerController.shared }
    @State private var showRestPanel = false
    @State private var confirmDeleteAll = false
    @State private var saveError: String?
    @State private var otherActiveId: UUID?

    init(sessionId: UUID) {
        self.sessionId = sessionId
        _sessions = Query(filter: #Predicate<WorkoutSession> { $0.id == sessionId })
        _allItems = Query(filter: #Predicate<WorkoutExercise> { $0.sessionId == sessionId }, sort: \WorkoutExercise.order)
    }

    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        Group {
            if let session = sessions.first {
                content(session)
            } else {
                // 削除された直後など
                Color.clear.onAppear { navigator.pop() }
            }
        }
        .background(Theme.background)
    }

    private func content(_ session: WorkoutSession) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 16) {
                    SessionMemoField(session: session)
                    ForEach(allItems) { item in
                        WorkoutExerciseBlock(
                            item: item,
                            onDelete: {
                                if !store.deleteExerciseAndSave(item) {
                                    saveError = "種目を削除できませんでした。もう一度お試しください。"
                                }
                            },
                            onCompleteSet: { startRest(for: item, in: session) },
                            onSetsChanged: { syncLiveActivity(session) },
                            onSaveFailed: { saveError = $0 }
                        )
                    }
                    addExerciseButtons(session)
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnOutsideTap()
            bottomBar(session)
        }
        .navigationTitle(AppRoute.dayTitle(session.date, suffix: " トレーニング"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // 右サイドドロワー（順序入替／記録全体を削除）。順序入替は段階2の後続で実装する
                Menu {
                    Button("記録全体を削除", role: .destructive) { confirmDeleteAll = true }
                } label: {
                    Image(systemName: "line.3.horizontal")
                }
                .accessibilityLabel("メニュー")
            }
        }
        .confirmationDialog("この日の記録全体を削除しますか？", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("削除する", role: .destructive) {
                // 削除後の session は読まない（止める休憩は、画面が持つ sessionId で決める）
                guard store.deleteSessionAndStopRest(session, sessionId: sessionId, rest: rest) else {
                    saveError = "記録を削除できませんでした。もう一度お試しください。"
                    return
                }
                WorkoutLiveActivity.shared.end(sessionId: sessionId)
                showRestPanel = false
                navigator.pop()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("種目とセットもすべて削除されます。元に戻せません。")
        }
        .alert("保存できませんでした", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
        .alert("ほかのトレーニングが実施中です", isPresented: Binding(get: { otherActiveId != nil }, set: { if !$0 { otherActiveId = nil } })) {
            Button("実施中の記録を開く") {
                if let id = otherActiveId { navigator.showWorkout(sessionId: id) }
            }
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("同時に2つのトレーニングは開始できません。実施中の記録を終えてから開始してください。")
        }
        .onAppear(perform: loadRestSettings)
        // ロック画面のトレーニング表示（実施中だけ）。画面を開いたとき・種目が増減したときに合わせる
        .onAppear { syncLiveActivity(session) }
        .onChange(of: allItems.map(\.id)) { syncLiveActivity(session) }
        .sheet(isPresented: $showRestPanel) {
            RestTimerPanel(controller: rest, sessionId: session.id)
                .presentationDetents([.medium, .large])
        }
    }

    /// 休憩タイマーの設定と通知設定を読み直す（設定画面で変えた分も反映する）。読めなければ鳴らさない・拡大しない。
    private func loadRestSettings() {
        rest.apply(settings: (try? store.restTimerSettings()) ?? .unreadable,
                   notificationsEnabled: store.restTimerNotificationEnabled())
    }

    /// ロック画面・Dynamic Island のトレーニング表示を、今の記録に合わせる（実施中のときだけ。2026-12-18）。
    /// 開始前・終了済みの記録を開いても、実施中のトレーニングの表示は変えない。
    private func syncLiveActivity(_ session: WorkoutSession) {
        guard session.status == .inProgress,
              let snapshot = try? store.liveSnapshot(for: session) else { return }
        WorkoutLiveActivity.shared.show(snapshot)
    }

    /// セットを完了したら休憩を始め、終わる時刻に通知とアラーム音を予約する（SPEC.md §8、S23）。
    /// 実施中のトレーニングのときだけ。開始前・終了済みの記録の修正では、今の休憩を開始・上書き・停止しない。
    /// 設定の「セット完了時に自動で拡大」がオンなら、拡大表示を開く。
    private func startRest(for item: WorkoutExercise, in session: WorkoutSession) {
        guard RestStartRule.startsRest(sessionStatus: session.status, setCompleted: true) else { return }
        loadRestSettings()
        let name = try? store.fetchExercise(id: item.exerciseId)?.name
        if rest.start(seconds: item.restSec, exerciseName: name, sessionId: session.id) {
            showRestPanel = true
        }
    }

    // MARK: - 種目の追加（最後の種目の下。2026-12-16 本人要望）

    /// 「履歴から読み込む」「メニューを追加」。選んだ種目はこのトレーニングの末尾に入り、この画面へ戻る。
    private func addExerciseButtons(_ session: WorkoutSession) -> some View {
        HStack(spacing: 12) {
            Button { navigator.push(.workoutHistorySelect(sessionId: session.id)) } label: {
                Text("履歴から読み込む")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.text)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.subtext.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.pressable)
            Button { navigator.push(.workoutMenuSelect(sessionId: session.id)) } label: {
                Label("メニューを追加", systemImage: "plus")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.background)
                    .background(Theme.text, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.pressable)
        }
        .padding(.top, 4)
    }

    // MARK: - 下部バー

    @ViewBuilder
    private func bottomBar(_ session: WorkoutSession) -> some View {
        switch session.status {
        case .planned:
            Button {
                switch store.startAndSave(session) {
                case .started:
                    // トレーニングを開始したら、ロック画面に表示を出す
                    syncLiveActivity(session)
                case .failed:
                    saveError = "入力はそのままです。もう一度「トレーニングを開始する」を押してください。"
                case .otherActive(let id):
                    otherActiveId = id
                }
            } label: {
                Text("トレーニングを開始する")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(Theme.onPrimary)
                    .background(allItems.isEmpty ? Theme.subtext : Theme.text,
                                in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.pressable(scale: 0.98))
            .disabled(allItems.isEmpty)
            .padding()
            .background(Theme.card)
        case .inProgress:
            VStack(spacing: 0) {
                WorkoutTimerBar(session: session, restTimer: rest.belongs(to: session.id) ? rest.timer : nil,
                                onTapRest: { showRestPanel = true }) {
                    guard store.finishAndSave(session) else {
                        saveError = "入力はそのままです。もう一度「終了」を押してください。"
                        return
                    }
                    rest.stop(ifSessionId: session.id)
                    // 終了したら、ロック画面の表示を消す
                    WorkoutLiveActivity.shared.end(sessionId: session.id)
                    showRestPanel = false
                    navigator.showDetail(sessionId: session.id)
                }
            }
            .background(Theme.card)
        case .completed:
            EmptyView()
        }
    }
}

/// 全体メモ欄。
private struct SessionMemoField: View {
    @Bindable var session: WorkoutSession

    var body: some View {
        TextField("全体メモ", text: $session.memo, axis: .vertical)
            .lineLimit(1...4)
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            .keepsKeyboardOnTap()
    }
}

/// 実施中の下部バー: 休憩タイマー｜総時間（経過）｜終了。
private struct WorkoutTimerBar: View {
    let session: WorkoutSession
    /// このトレーニングの休憩（ほかのトレーニングの休憩なら nil で「--:--」）。
    let restTimer: RestTimer?
    /// 休憩タイマーをタップしたら拡大表示を開く。
    let onTapRest: () -> Void
    let onFinish: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 12) {
                Button(action: onTapRest) {
                    VStack(spacing: 2) {
                        Label("休憩タイマー", systemImage: "timer")
                            .font(.caption)
                            .foregroundStyle(Theme.subtext)
                        let remaining = restTimer?.displayRemaining(drawnAt: context.date)
                        Text(remaining.map(TimeFormat.minutesSeconds) ?? "--:--")
                            .font(.title3.monospacedDigit().bold())
                            .foregroundStyle(remaining == 0 ? Theme.accentText : Theme.text)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityElement(children: .combine)
                .accessibilityHint("大きく表示して、時間の調整やスキップができます")

                VStack(spacing: 2) {
                    Text("総時間")
                        .font(.caption)
                        .foregroundStyle(Theme.subtext)
                    Text(TimeFormat.minutesSeconds(elapsed(at: context.date)))
                        .font(.title3.monospacedDigit().bold())
                        .foregroundStyle(Theme.text)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)

                Button(action: onFinish) {
                    Text("終了")
                        .font(.headline)
                        .frame(width: 96, height: 48)
                        .foregroundStyle(Theme.onPrimary)
                        .background(Theme.primary, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.pressable)
            }
            .padding()
            .background(Theme.card)
        }
    }

    private func elapsed(at now: Date) -> Int {
        guard let start = session.startedAt else { return 0 }
        return max(0, Int(now.timeIntervalSince(start)))
    }
}

/// 種目ブロック（ヘッダー、休憩、メモ、セット表、セットの追加・削除）。
private struct WorkoutExerciseBlock: View {
    @Bindable var item: WorkoutExercise
    let onDelete: () -> Void
    let onCompleteSet: () -> Void
    /// セットの完了・追加・削除のあと（ロック画面の表示を書き換える）
    let onSetsChanged: () -> Void
    let onSaveFailed: (String) -> Void
    @Environment(\.modelContext) private var modelContext
    @Query private var sets: [WorkoutSet]
    @Query private var masters: [Exercise]
    @State private var confirmDelete = false
    @State private var showRecent = false
    @State private var showDetail = false
    @State private var showMenu = false
    /// 前回メモ（例: 26.11.18（水）／高さ19）。メモ欄が空のときに欄内に出す。
    @State private var previousMemo: String?

    init(item: WorkoutExercise, onDelete: @escaping () -> Void, onCompleteSet: @escaping () -> Void,
         onSetsChanged: @escaping () -> Void, onSaveFailed: @escaping (String) -> Void) {
        self.onSaveFailed = onSaveFailed
        self.onSetsChanged = onSetsChanged
        self.item = item
        self.onDelete = onDelete
        self.onCompleteSet = onCompleteSet
        let itemId = item.id
        let exerciseId = item.exerciseId
        _sets = Query(filter: #Predicate<WorkoutSet> { $0.workoutExerciseId == itemId }, sort: \WorkoutSet.order)
        _masters = Query(filter: #Predicate<Exercise> { $0.id == exerciseId })
    }

    private var exercise: Exercise? { masters.first }
    private var recordType: RecordType { exercise?.recordType ?? .weightReps }
    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            HStack {
                Label(TimeFormat.minutesSeconds(item.restSec), systemImage: "timer")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.subtext)
                Spacer()
            }
            HStack(spacing: 8) {
                TextField(previousMemo ?? "メモを入力", text: $item.memo)
                    .padding(10)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 10))
                    .keepsKeyboardOnTap()
                Button("最近の記録") { showRecent = true }
                    .font(.caption.bold())
                    .tint(Theme.primary)
            }
            SetTable(sets: sets, recordType: recordType, onCompleteSet: onCompleteSet, onSetsChanged: onSetsChanged)
            HStack(spacing: 12) {
                Button {
                    if store.removeLastSetAndSave(from: item) {
                        onSetsChanged()
                    } else {
                        onSaveFailed("セットを削除できませんでした。入力はそのままです。もう一度お試しください。")
                    }
                } label: {
                    Label("セット削除", systemImage: "minus")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.subtext.opacity(0.4)))
                }
                .disabled(sets.count <= 1)
                Button {
                    if store.addSetAndSave(to: item) {
                        onSetsChanged()
                    } else {
                        onSaveFailed("セットを追加できませんでした。入力はそのままです。もう一度お試しください。")
                    }
                } label: {
                    Label("セット追加", systemImage: "plus")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.subtext.opacity(0.4)))
                }
            }
            .foregroundStyle(Theme.text)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
        .confirmationDialog("\(exercise?.name ?? "種目")を削除しますか？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("削除する", role: .destructive, action: onDelete)
            Button("キャンセル", role: .cancel) {}
        }
        .sheet(isPresented: $showRecent) {
            RecentRecordSheet(item: item, exerciseName: exercise?.name ?? "種目")
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showDetail) {
            if let exercise { ExerciseDetailSheet(exercise: exercise) }
        }
        .sheet(isPresented: $showMenu) {
            ExerciseMenuSheet(item: item, exerciseName: exercise?.name ?? "種目", category: exercise?.category)
                .presentationDetents([.medium, .large])
        }
        .onAppear(perform: loadPreviousMemo)
    }

    /// 前回メモを読む（欄内の案内なので、読めなければ出さない）。
    private func loadPreviousMemo() {
        guard let memo = try? store.previousMemo(exerciseId: item.exerciseId, excluding: item.sessionId) else {
            previousMemo = nil
            return
        }
        previousMemo = "\(HistoryText.memoDate(memo.date))／\(memo.memo)"
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { showDetail = true } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(Theme.subtext)
            }
            .disabled(exercise == nil)
            .accessibilityLabel("種目の詳細")
            if let exercise {
                Text(exercise.category.tagCharacter)
                    .font(.caption.bold())
                    .foregroundStyle(exercise.category.textColor)
                    .frame(width: 24, height: 24)
                    .background(exercise.category.color.opacity(Theme.tagBackgroundOpacity), in: RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise?.name ?? "（不明な種目）")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                if item.supersetGroupId != nil {
                    Label("スーパーセット", systemImage: "link")
                        .font(.caption2.bold())
                        .foregroundStyle(Theme.primary)
                }
            }
            Spacer()
            Button { confirmDelete = true } label: {
                Image(systemName: "trash")
                    .foregroundStyle(Theme.subtext)
            }
            .accessibilityLabel("種目を削除")
            Button { showMenu = true } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Theme.subtext)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("種目メニュー")
        }
    }
}

/// セット表。列は記録タイプで変わる（SPEC.md §3 S08、S13）。
private struct SetTable: View {
    let sets: [WorkoutSet]
    let recordType: RecordType
    let onCompleteSet: () -> Void
    let onSetsChanged: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                ForEach(SetColumns.titles(for: recordType), id: \.self) { title in
                    Text(title)
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.subtext)
            ForEach(Array(sets.enumerated()), id: \.element.id) { index, set in
                SetRow(number: index + 1, set: set, recordType: recordType, onCompleteSet: onCompleteSet,
                       onSetsChanged: onSetsChanged)
            }
        }
    }
}

/// セット表の列見出し。
enum SetColumns {
    static func titles(for recordType: RecordType) -> [String] {
        switch recordType {
        case .weightReps: return ["セット", "kg", "回", "完了"]
        case .timeKcal: return ["セット", "時間", "kcal", "完了"]
        case .timeOnly: return ["セット", "時間", "完了"]
        case .repsOnly: return ["セット", "回", "完了"]
        }
    }
}

/// セット1行。完了にするとグレーアウトし、休憩タイマーが始まる（S09）。
private struct SetRow: View {
    let number: Int
    @Bindable var set: WorkoutSet
    let recordType: RecordType
    let onCompleteSet: () -> Void
    let onSetsChanged: () -> Void
    @State private var showDurationWheel = false

    var body: some View {
        HStack {
            Text("\(number)")
                .frame(maxWidth: .infinity)
            switch recordType {
            case .weightReps:
                numberField(value: $set.weightKg)
                intField(value: $set.reps)
            case .timeKcal:
                durationField
                numberField(value: $set.kcal)
            case .timeOnly:
                durationField
            case .repsOnly:
                intField(value: $set.reps)
            }
            Button {
                set.setCompleted(!set.isCompleted)
                onSetsChanged()
                if set.isCompleted { onCompleteSet() }
            } label: {
                Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.title3)
                    .foregroundStyle(set.isCompleted ? Theme.accent : Theme.subtext)
            }
            .buttonStyle(.pressable(scale: 0.85))
            .frame(maxWidth: .infinity)
            .accessibilityLabel(set.isCompleted ? "完了を外す" : "完了にする")
            // セット完了は節目なので、控えめな触覚を添える（完了を外したときは鳴らさない）
            .sensoryFeedback(trigger: set.isCompleted) { _, isCompleted in
                isCompleted ? .impact(flexibility: .soft, intensity: 0.6) : nil
            }
        }
        .foregroundStyle(Theme.text)
        .opacity(set.isCompleted ? 0.45 : 1)
        .animation(TouchFeel.toggle, value: set.isCompleted)
        .sheet(isPresented: $showDurationWheel) {
            DurationWheelSheet(title: "時間", initialSeconds: set.durationSec,
                               maximumSeconds: TimeFormat.maxSeconds) { seconds in
                set.durationSec = seconds
                return .applied
            }
        }
    }

    private func numberField(value: Binding<Double>) -> some View {
        SetNumericField(value: value, format: FloatingPointFormatStyle<Double>.number, keyboard: .decimalPad)
            .modifier(SetCellStyle())
            .keepsKeyboardOnTap()
    }

    private func intField(value: Binding<Int>) -> some View {
        SetNumericField(value: value, format: IntegerFormatStyle<Int>.number, keyboard: .numberPad)
            .modifier(SetCellStyle())
            .keepsKeyboardOnTap()
    }

    private var durationField: some View {
        Button { showDurationWheel = true } label: {
            Text(TimeFormat.hoursMinutesSeconds(set.durationSec))
                .modifier(SetCellStyle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("時間")
        .accessibilityValue(Text(TimeFormat.hoursMinutesSeconds(set.durationSec)))
    }
}

/// 入力欄: 白・角丸・枠線（SPEC.md §3 S08）。
private struct SetCellStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .multilineTextAlignment(.center)
            .padding(.vertical, 8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.subtext.opacity(0.35)))
            .frame(maxWidth: .infinity)
    }
}
