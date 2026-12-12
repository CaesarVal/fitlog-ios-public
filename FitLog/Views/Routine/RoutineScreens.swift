import SwiftUI
import SwiftData

// MARK: - S19 ルーティン作成

/// S19 ルーティン作成（SPEC.md §3 S07）。まず名前を入れ、下の2ボタンから種目を足す（名前が空なら無効）。
/// ボタンを押した時点でルーティンを作り、種目を選び終えたら編集（S20）へ進む。
struct RoutineCreateView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigator.self) private var navigator
    @State private var name = ""
    /// 作成済みのルーティン（選択画面から戻ってきたら、作り直さずに名前だけ合わせる）。
    @State private var createdId: UUID?
    @State private var saveFailed = false
    @FocusState private var focused: Bool

    private var canProceed: Bool { WorkoutStore.routineName(name) != nil }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("ルーティン名")
                    .font(.caption)
                    .foregroundStyle(Theme.subtext)
                TextField("ルーティン名を入力してください", text: $name)
                    .focused($focused)
                    .submitLabel(.done)
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding()
            Spacer()
            HStack(spacing: 12) {
                Button { proceed(to: { .routineHistorySelect(routineId: $0) }) } label: {
                    Text("以前の履歴から選択")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(canProceed ? Theme.primary : Theme.subtext)
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .stroke(canProceed ? Theme.primary : Theme.subtext, lineWidth: 1.5))
                }
                .disabled(!canProceed)
                Button { proceed(to: { .routineMenuSelect(routineId: $0) }) } label: {
                    Text("メニューから選択")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(.white)
                        .background(canProceed ? Theme.primary : Theme.subtext, in: RoundedRectangle(cornerRadius: 12))
                }
                .disabled(!canProceed)
            }
            .padding()
            .background(Theme.card)
        }
        .background(Theme.background)
        .navigationTitle("ルーティン作成")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = createdId == nil }
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("入力はそのままです。もう一度お試しください。")
        }
    }

    private func proceed(to route: (UUID) -> AppRoute) {
        let store = WorkoutStore(context: modelContext)
        if let id = createdId, let routine = try? store.fetchRoutine(id: id) {
            guard store.renameRoutineAndSave(routine, to: name) else { saveFailed = true; return }
            navigator.push(route(id))
            return
        }
        guard let routine = store.createRoutineAndSave(name: name) else { saveFailed = true; return }
        createdId = routine.id
        navigator.push(route(routine.id))
    }
}

// MARK: - S20 ルーティン編集

/// S20 ルーティン編集（SPEC.md §3 S07）。先頭にルーティン名、その下に種目ブロック
/// （完了チェック・メモ・休憩はなし。セット表は記録タイプの列だけ）。最下部に「履歴から読み込む」「メニューを追加」。
/// 目標セットの入力はその場で反映し、画面を離れるとき・ほかの操作の前に保存する。
struct RoutineEditView: View {
    let routineId: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppNavigator.self) private var navigator
    @State private var routine: Routine?
    @State private var entries: [RoutineEntry] = []
    @State private var name = ""
    @State private var loadFailed = false
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool

    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 16) {
                    if loadFailed {
                        LoadFailedView(retry: reload)
                    } else {
                        nameField
                        if entries.isEmpty {
                            Text("下のボタンから種目を追加してください")
                                .font(.subheadline)
                                .foregroundStyle(Theme.subtext)
                                .padding(.top, 24)
                        }
                        ForEach(entries) { entry in
                            RoutineExerciseBlock(entry: entry,
                                                 onDelete: { delete(entry) },
                                                 onError: { errorMessage = $0 })
                        }
                    }
                }
                .padding()
            }
            bottomButtons
        }
        .background(Theme.background)
        .navigationTitle("ルーティン編集")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .onDisappear(perform: commit)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { commit() }
        }
        .alert("保存できませんでした", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ルーティン名")
                .font(.caption)
                .foregroundStyle(Theme.subtext)
            TextField("ルーティン名を入力してください", text: $name)
                .focused($nameFocused)
                .submitLabel(.done)
                .onSubmit(commitName)
                .onChange(of: nameFocused) { _, isFocused in
                    if !isFocused { commitName() }
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var bottomButtons: some View {
        HStack(spacing: 12) {
            Button { goPick(.routineHistorySelect(routineId: routineId)) } label: {
                Text("履歴から読み込む")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.text)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.subtext.opacity(0.5), lineWidth: 1))
            }
            Button { goPick(.routineMenuSelect(routineId: routineId)) } label: {
                Text("メニューを追加")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(.white)
                    .background(Theme.text, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding()
        .background(Theme.card)
        .disabled(routine == nil)
    }

    private func reload() {
        do {
            guard let found = try store.fetchRoutine(id: routineId) else {
                // 削除された
                navigator.pop()
                return
            }
            routine = found
            if !nameFocused { name = found.name }
            entries = try store.routineEntries(routineId: routineId)
            loadFailed = false
        } catch {
            entries = []
            loadFailed = true
        }
    }

    /// 名前を保存する。空にしたら元の名前に戻す（ルーティン名は必須）。
    private func commitName() {
        guard let routine else { return }
        guard WorkoutStore.routineName(name) != nil else {
            name = routine.name
            return
        }
        if !store.renameRoutineAndSave(routine, to: name) {
            errorMessage = "ルーティン名を保存できませんでした。もう一度お試しください。"
        }
    }

    /// 入力をまとめて保存する（画面を離れるとき・アプリが裏に回るとき）。
    private func commit() {
        if WorkoutStore.routineName(name) != nil, let routine, routine.name != WorkoutStore.routineName(name) {
            _ = store.renameRoutineAndSave(routine, to: name)
        }
        _ = store.save()
    }

    private func goPick(_ route: AppRoute) {
        commitName()
        navigator.push(route)
    }

    private func delete(_ entry: RoutineEntry) {
        if !store.deleteRoutineExerciseAndSave(entry.item) {
            errorMessage = "種目を削除できませんでした。もう一度お試しください。"
        }
        reload()
    }
}

/// ルーティンの種目ブロック（部位バッジ・種目名・ゴミ箱、目標セット表、セット追加・削除）。
private struct RoutineExerciseBlock: View {
    let entry: RoutineEntry
    let onDelete: () -> Void
    let onError: (String) -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var sets: [RoutineTargetSet] = []
    @State private var confirmDelete = false

    private var recordType: RecordType { entry.exercise?.recordType ?? .weightReps }
    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let exercise = entry.exercise {
                    Text(exercise.category.tagCharacter)
                        .font(.caption.bold())
                        .foregroundStyle(exercise.category.color)
                        .frame(width: 24, height: 24)
                        .background(exercise.category.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                }
                Text(entry.exercise?.name ?? "（不明な種目）")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                Button { confirmDelete = true } label: {
                    Image(systemName: "trash").foregroundStyle(Theme.subtext)
                }
                .accessibilityLabel("種目を削除")
            }
            VStack(spacing: 6) {
                HStack {
                    ForEach(RoutineColumns.titles(for: recordType), id: \.self) { title in
                        Text(title).frame(maxWidth: .infinity)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.subtext)
                ForEach(sets.indices, id: \.self) { index in
                    RoutineTargetRow(number: index + 1, recordType: recordType, target: binding(at: index))
                }
            }
            HStack(spacing: 12) {
                Button {
                    commit()
                    if store.removeLastTargetSetAndSave(from: entry.item) {
                        sets = entry.item.sets
                    } else {
                        onError("セットを削除できませんでした。入力はそのままです。もう一度お試しください。")
                    }
                } label: {
                    Label("セット削除", systemImage: "minus")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.subtext.opacity(0.4)))
                }
                .disabled(sets.count <= 1)
                Button {
                    commit()
                    if store.addTargetSetAndSave(to: entry.item, recordType: recordType) {
                        sets = entry.item.sets
                    } else {
                        onError("セットを追加できませんでした。入力はそのままです。もう一度お試しください。")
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
        .onAppear { sets = entry.item.sets }
        .confirmationDialog("\(entry.exercise?.name ?? "種目")をルーティンから削除しますか？",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("削除する", role: .destructive, action: onDelete)
            Button("キャンセル", role: .cancel) {}
        }
    }

    /// 1セット分の入力。変えたらその場でルーティンへ反映する（保存は画面を離れるとき）。
    private func binding(at index: Int) -> Binding<RoutineTargetSet> {
        Binding(
            get: { index < sets.count ? sets[index] : WorkoutStore.blankTarget(for: recordType) },
            set: { value in
                guard index < sets.count else { return }
                sets[index] = value
                commit()
            }
        )
    }

    private func commit() {
        store.setTargets(sets, of: entry.item)
    }
}

/// 目標セット表の列見出し（完了列はない。SPEC.md §3 S07 の S20）。
enum RoutineColumns {
    static func titles(for recordType: RecordType) -> [String] {
        SetColumns.titles(for: recordType).filter { $0 != "完了" }
    }
}

/// 目標セット1行。記録タイプで入力欄が変わる。
private struct RoutineTargetRow: View {
    let number: Int
    let recordType: RecordType
    @Binding var target: RoutineTargetSet

    var body: some View {
        HStack {
            Text("\(number)")
                .frame(maxWidth: .infinity)
                .foregroundStyle(Theme.subtext)
            switch recordType {
            case .weightReps:
                numberField(weightBinding, decimals: true)
                numberField(repsBinding, decimals: false)
            case .timeKcal:
                DurationField(seconds: durationBinding)
                numberField(kcalBinding, decimals: true)
            case .timeOnly:
                DurationField(seconds: durationBinding)
            case .repsOnly:
                numberField(repsBinding, decimals: false)
            }
        }
        .font(.body.monospacedDigit())
    }

    private var weightBinding: Binding<Double> {
        Binding(get: { target.weightKg ?? 0 }, set: { target.weightKg = max(0, $0) })
    }
    private var repsBinding: Binding<Double> {
        Binding(get: { Double(target.reps ?? 0) }, set: { target.reps = max(0, Int($0)) })
    }
    private var kcalBinding: Binding<Double> {
        Binding(get: { target.kcal ?? 0 }, set: { target.kcal = max(0, $0) })
    }
    private var durationBinding: Binding<Int> {
        Binding(get: { target.durationSec ?? 0 }, set: { target.durationSec = max(0, $0) })
    }

    private func numberField(_ value: Binding<Double>, decimals: Bool) -> some View {
        TextField("0", value: value, format: .number.precision(.fractionLength(0...(decimals ? 2 : 0))))
            .keyboardType(decimals ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .padding(.vertical, 6)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: .infinity)
    }
}

/// 時間の入力（「15」は15分、「15:30」は15分30秒、「1:15:00」は1時間15分）。読めない入力は元に戻す。
private struct DurationField: View {
    @Binding var seconds: Int
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("00:00:00", text: $text)
            .keyboardType(.numbersAndPunctuation)
            .multilineTextAlignment(.center)
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onAppear { text = TimeFormat.hoursMinutesSeconds(seconds) }
            .padding(.vertical, 6)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: .infinity)
    }

    private func commit() {
        if let value = TimeFormat.parseDuration(text) { seconds = value }
        text = TimeFormat.hoursMinutesSeconds(seconds)
    }
}

// MARK: - S07 ルーティンから選択

/// S07 ルーティンから選択（S04 から。SPEC.md §3 S07）。MYルーティンを選ぶと、その日の予定へ読み込んで
/// トレーニング編集（S08）へ進む。種目のないルーティンは選べない。
struct RoutineSelectView: View {
    let day: Date
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigator.self) private var navigator
    @State private var summaries: [RoutineSummary] = []
    @State private var loadFailed = false
    @State private var saveFailed = false

    var body: some View {
        Group {
            if loadFailed {
                LoadFailedView(retry: reload)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if summaries.isEmpty {
                VStack(spacing: 12) {
                    Text("MYルーティンがありません")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Text("ルーティンタブで作成できます。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.subtext)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        ForEach(summaries) { summary in
                            Button { load(summary) } label: {
                                RoutineCard(summary: summary)
                            }
                            .disabled(summary.exerciseCount == 0)
                            .opacity(summary.exerciseCount == 0 ? 0.5 : 1)
                        }
                    } header: {
                        Text("MYルーティンリスト")
                    } footer: {
                        Text("選んだルーティンの種目と目標セットを、この日の予定に追加します。")
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(Theme.background)
        .navigationTitle("ルーティンから選択")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .alert("読み込めませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。種目の情報が見つからないルーティンは読み込めません。")
        }
    }

    private func reload() {
        do {
            summaries = try WorkoutStore(context: modelContext).routineSummaries()
            loadFailed = false
        } catch {
            summaries = []
            loadFailed = true
        }
    }

    private func load(_ summary: RoutineSummary) {
        guard let session = WorkoutStore(context: modelContext).loadRoutineAndSave(summary.routine, on: day) else {
            saveFailed = true
            return
        }
        navigator.showWorkout(sessionId: session.id)
    }
}
