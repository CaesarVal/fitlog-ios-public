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
    @State private var errorMessage: String?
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
                        .foregroundStyle(Theme.onPrimary)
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
        .alert("保存できませんでした", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    /// ルーティンを用意してから選択画面へ進む。用意できなければ進まず、入力を残して再試行できるようにする。
    private func proceed(to route: (UUID) -> AppRoute) {
        switch WorkoutStore(context: modelContext).prepareRoutineForPick(existingId: createdId, name: name) {
        case .success(let routine):
            createdId = routine.id
            navigator.push(route(routine.id))
        case .failure(.loadFailed):
            errorMessage = "作成中のルーティンを読み込めませんでした。入力はそのままです。もう一度お試しください。"
        case .failure:
            errorMessage = "入力はそのままです。もう一度お試しください。"
        }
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
    /// 名前の保存に失敗した（読み直しで入力中の名前を上書きしない）。
    @State private var nameUnsaved = false
    /// 戻る前の保存に失敗した（もう一度保存して戻るか、編集を続けるかを選ぶ）。
    @State private var leaveFailed = false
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
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnOutsideTap()
            bottomButtons
        }
        .background(Theme.background)
        .navigationTitle("ルーティン編集")
        .navigationBarTitleDisplayMode(.inline)
        // 戻る前に保存を確かめる（標準の戻るボタンとスワイプでは、保存の失敗を受け止められないため）
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: leave) {
                    Label("戻る", systemImage: "chevron.backward")
                        .labelStyle(.titleAndIcon)
                }
            }
        }
        .onAppear(perform: reload)
        // タブの切り替えなど、戻る以外で画面が隠れたときも保存する。失敗したら入力中の名前を画面の外に残す
        .onDisappear { commit() }
        .alert("保存できませんでした", isPresented: $leaveFailed) {
            Button("もう一度保存して戻る", action: leave)
            Button("編集を続ける", role: .cancel) {}
        } message: {
            Text("入力はそのままです。保存できるまで、この画面に留まります。")
        }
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
                .onSubmit { commitName() }
                .onChange(of: nameFocused) { _, isFocused in
                    if !isFocused { commitName() }
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                .keepsKeyboardOnTap()
        }
    }

    private var bottomButtons: some View {
        HStack(spacing: 12) {
            Button { goPick(.routineHistorySelect(routineId: routineId)) } label: {
                Text("履歴から読み込む")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.text)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.subtext.opacity(0.5), lineWidth: 1))
            }
            Button { goPick(.routineMenuSelect(routineId: routineId)) } label: {
                Text("メニューを追加")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.background)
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
            if let draft = RoutineNameDrafts.draft(for: routineId) {
                // 前に保存できなかった名前があれば、それを入力欄に戻して再試行できるようにする
                name = draft
                nameUnsaved = true
            } else if !nameFocused && !nameUnsaved {
                name = found.name
            }
            entries = try store.routineEntries(routineId: routineId)
            loadFailed = false
        } catch {
            entries = []
            loadFailed = true
        }
    }

    /// 名前を保存する。空にしたら元の名前に戻す（ルーティン名は必須）。失敗したら入力を残して false。
    @discardableResult
    private func commitName() -> Bool {
        guard let routine else { return false }
        guard WorkoutStore.routineName(name) != nil else {
            name = routine.name
            nameUnsaved = false
            return true
        }
        guard store.renameRoutineAndSave(routine, to: name) else {
            nameUnsaved = true
            RoutineNameDrafts.keep(name, for: routineId)
            errorMessage = "ルーティン名を保存できませんでした。入力はそのままです。もう一度お試しください。"
            return false
        }
        nameUnsaved = false
        RoutineNameDrafts.clear(for: routineId)
        return true
    }

    /// 名前と目標セットをまとめて保存する。失敗したら知らせ、入力は残す（画面を離れるとき・アプリが裏に回るとき・選択画面へ進む前）。
    @discardableResult
    private func commit() -> Bool {
        guard let routine else { return false }
        if WorkoutStore.routineName(name) == nil { name = routine.name }
        guard store.saveRoutineEdits(routine, name: name) else {
            nameUnsaved = routine.name != WorkoutStore.routineName(name)
            if nameUnsaved { RoutineNameDrafts.keep(name, for: routineId) }
            errorMessage = "ルーティンを保存できませんでした。入力はそのままです。もう一度お試しください。"
            return false
        }
        nameUnsaved = false
        RoutineNameDrafts.clear(for: routineId)
        return true
    }

    /// 戻る。保存できたときだけ戻り、失敗したらこの画面に留まって再試行できるようにする。
    private func leave() {
        nameFocused = false
        guard commit() else {
            errorMessage = nil
            leaveFailed = true
            return
        }
        navigator.pop()
    }

    /// 保存できたときだけ選択画面へ進む（保存に失敗したままでは進まず、再試行できるようにする）。
    private func goPick(_ route: AppRoute) {
        nameFocused = false
        guard commit() else { return }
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
                        .foregroundStyle(exercise.category.textColor)
                        .frame(width: 24, height: 24)
                        .background(exercise.category.color.opacity(Theme.tagBackgroundOpacity), in: RoundedRectangle(cornerRadius: 6))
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
/// どの欄も、正しい値になった時点でその場で反映する（確定キーを押す前にセットを足したり画面を離れたりしても取りこぼさない）。
/// 読めない・範囲外の入力は反映せず、欄を離れたら今の値の表示に戻す。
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
                weightField
                repsField
            case .timeKcal:
                DurationField(seconds: Binding(get: { target.durationSec ?? 0 }, set: { target.durationSec = $0 }))
                kcalField
            case .timeOnly:
                DurationField(seconds: Binding(get: { target.durationSec ?? 0 }, set: { target.durationSec = $0 }))
            case .repsOnly:
                repsField
            }
        }
        .font(.body.monospacedDigit())
    }

    private var weightField: some View {
        TargetTextField(value: $target.weightKg, keyboard: .decimalPad,
                        display: { RoutineTargetInput.text($0 ?? 0) },
                        parse: { RoutineTargetInput.weight($0).map { .some($0) } })
    }

    private var kcalField: some View {
        TargetTextField(value: $target.kcal, keyboard: .decimalPad,
                        display: { RoutineTargetInput.text($0 ?? 0) },
                        parse: { RoutineTargetInput.kcal($0).map { .some($0) } })
    }

    private var repsField: some View {
        TargetTextField(value: $target.reps, keyboard: .numberPad,
                        display: { String($0 ?? 0) },
                        parse: { RoutineTargetInput.reps($0).map { .some($0) } })
    }
}

/// 目標セットの入力欄。文字が変わるたびに parse で読み、読めたら反映する。欄を離れたら表示を今の値に揃える。
/// 欄を空にしたら編集開始時の値（未設定なら未設定のまま）へ戻す。最初に打った文字は元の数字を置き換える（NumericFieldEdit）。
private struct TargetTextField<Value: Equatable>: View {
    @Binding var value: Value
    let keyboard: UIKeyboardType
    let display: (Value) -> String
    let parse: (String) -> Value?
    @State private var text = ""
    @State private var edit = NumericFieldEdit<Value>()
    @FocusState private var focused: Bool

    private var inputText: String { SetInputText.withZeroPlaceholder(display(value)) }

    var body: some View {
        TextField("0", text: Binding(get: { text }, set: { typed in
            let newValue = edit.replacingOriginal(typed)
            text = newValue
            if let next = edit.value(for: newValue, current: value, parse: parse), next != value {
                value = next
            }
        }))
            .keyboardType(keyboard)
            .multilineTextAlignment(.center)
            .focused($focused)
            .onAppear { text = inputText }
            .onChange(of: focused) { _, isFocused in
                if isFocused {
                    edit.begin(value, text: inputText)
                } else {
                    edit.end()
                    text = inputText
                }
            }
            .onChange(of: inputText) { _, newValue in
                if !focused { text = newValue }
            }
            .padding(.vertical, 6)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: .infinity)
            .keepsKeyboardOnTap()
    }
}

/// ルーティンの有酸素時間も、ホイールで確定した値だけを反映する。
private struct DurationField: View {
    @Binding var seconds: Int
    @State private var showWheel = false

    var body: some View {
        Button { showWheel = true } label: {
            Text(TimeFormat.hoursMinutesSeconds(seconds))
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("時間")
        .accessibilityValue(Text(TimeFormat.hoursMinutesSeconds(seconds)))
        .sheet(isPresented: $showWheel) {
            DurationWheelSheet(title: "時間", initialSeconds: seconds,
                               maximumSeconds: TimeFormat.maxSeconds) { newValue in
                seconds = newValue
                return .applied
            }
        }
    }
}

/// 保存できなかったルーティン名（画面を閉じても残し、次に編集画面を開いたときに入力欄へ戻す）。
/// 目標セットはルーティンへ反映済みで、アプリの保存領域（context）に未保存のまま残るので、ここでは名前だけを持つ。
@MainActor
enum RoutineNameDrafts {
    private static var names: [UUID: String] = [:]

    static func keep(_ name: String, for routineId: UUID) { names[routineId] = name }
    static func draft(for routineId: UUID) -> String? { names[routineId] }
    static func clear(for routineId: UUID) { names[routineId] = nil }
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
                .themedListBackground()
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
