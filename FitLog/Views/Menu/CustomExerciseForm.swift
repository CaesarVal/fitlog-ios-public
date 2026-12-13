import SwiftUI
import SwiftData

/// 自作種目の作成・編集フォーム（S15、本人確定の A案）。
/// 記録やルーティンで使われている種目は記録方式を変えられない。変えたいときは「別の種目として作成」で新しく作る。
struct CustomExerciseForm: View {
    enum Mode {
        case create
        case edit(Exercise)
    }

    let mode: Mode
    var onSaved: (Exercise) -> Void = { _ in }
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CustomExerciseDraft.blank
    @State private var metsText = "4"
    /// METs 欄を書き換えたか（書き換えていなければ元の値を丸めずに保つ）。
    @State private var metsEdited = false
    /// 開いたときの METs（丸めない元の値）と、その表示。
    @State private var originalMets: Double = 4
    @State private var originalMetsText = "4"
    @State private var recordTypeLocked = false
    /// 記録の件数（カテゴリー変更の影響の説明に使う）。読めなかったときは nil（「記録なし」とは区別する）。
    @State private var recordCount: Int? = 0
    /// 保存前に確かめる影響（カテゴリー変更で過去の表示が変わる）。
    @State private var pendingImpacts: [CustomExerciseEditImpact] = []
    /// 記録方式を変えて別の種目として作る（編集中の種目はそのまま）。
    @State private var creatingVariant = false
    @State private var errorMessage: String?
    @State private var didLoad = false

    private var editing: Exercise? {
        if case .edit(let exercise) = mode, !creatingVariant { return exercise }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("種目") {
                    TextField("種目名", text: $draft.name)
                    Picker("カテゴリー", selection: $draft.category) {
                        ForEach(BodyPart.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    if let exercise = editing, draft.category != exercise.category {
                        if let count = recordCount {
                            if count > 0 {
                                // 保存前に影響が分かるように、変えた時点で説明を出す
                                Text(CustomExerciseEditImpact.categoryChangesHistory(
                                    from: exercise.category, to: draft.category, records: count).message)
                                    .font(.caption)
                                    .foregroundStyle(Theme.restOver)
                                Button("別の種目として作成") { startVariant() }
                                    .font(.caption.bold())
                            }
                        } else {
                            // 読めなかったときは「記録なし」とは扱わない。保存の前にもう一度確かめる
                            Text("記録の件数を確認できませんでした。カテゴリーを変えると、過去の記録の表示も変わる場合があります。保存するときにもう一度確認します。")
                                .font(.caption)
                                .foregroundStyle(Theme.restOver)
                            Button("もう一度確認する") { reloadRecordCount() }
                                .font(.caption.bold())
                        }
                    }
                    Picker("ツール", selection: $draft.tool) {
                        ForEach(ExerciseTool.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    TextField("パーツ（例: 上腕三頭筋）", text: $draft.partDetail)
                }
                Section {
                    Picker("タイプ", selection: $draft.recordType) {
                        ForEach(RecordType.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .disabled(editing != nil && recordTypeLocked)
                    if editing != nil && recordTypeLocked {
                        Button("記録方式を変えて別の種目として作成") { startVariant() }
                    }
                } header: {
                    Text("記録方式")
                } footer: {
                    if editing != nil && recordTypeLocked {
                        Text("この種目は記録やルーティンで使われているため、記録方式を変えられません。過去の記録を守るため、変えるときは別の種目として作成します。")
                    } else if creatingVariant {
                        Text("新しい種目として作成します。元の種目と過去の記録はそのままです。")
                    }
                }
                Section {
                    TextField("METs", text: $metsText)
                        .keyboardType(.decimalPad)
                        .onChange(of: metsText) { _, text in
                            // 開いたときの表示のままなら書き換えていない（元の値を丸めずに保つ）
                            metsEdited = text != originalMetsText
                            if let value = MetsInput.resolve(original: originalMets, text: text, edited: metsEdited) {
                                draft.mets = value
                            }
                        }
                    Picker("休憩時間", selection: $draft.defaultRestSec) {
                        ForEach(RestOptions.seconds, id: \.self) { seconds in
                            Text(seconds == 0 ? "なし" : TimeFormat.minutesSeconds(seconds)).tag(seconds)
                        }
                    }
                    Picker("動作パターン", selection: $draft.animationPattern) {
                        ForEach(AnimationPatternCatalog.all, id: \.id) { pattern in
                            Text(pattern.name).tag(pattern.id)
                        }
                    }
                } footer: {
                    Text("動作パターンは、アニメーションの割り当てに使います。")
                }
            }
            .themedListBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save(confirmed: false) }
                        .disabled(draft.problem != nil || Double(metsText.replacingOccurrences(of: ",", with: ".")) == nil)
                }
            }
            .alert("保存できませんでした", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .confirmationDialog("過去の記録の表示も変わります", isPresented: Binding(
                get: { !pendingImpacts.isEmpty }, set: { if !$0 { pendingImpacts = [] } }), titleVisibility: .visible) {
                Button("このまま保存する") {
                    pendingImpacts = []
                    save(confirmed: true)
                }
                Button("別の種目として作成") {
                    pendingImpacts = []
                    startVariant()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text(pendingImpacts.map(\.message).joined(separator: "\n"))
            }
            .onAppear(perform: load)
        }
    }

    private var title: String {
        if creatingVariant { return "別の種目として作成" }
        return editing == nil ? "自作種目を作成" : "自作種目を編集"
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if case .edit(let exercise) = mode {
            draft = CustomExerciseDraft(exercise)
            originalMets = exercise.mets
            originalMetsText = MetsInput.text(exercise.mets)
            metsText = originalMetsText
            metsEdited = false
            let store = WorkoutStore(context: modelContext)
            recordTypeLocked = (try? store.isRecordTypeLocked(exercise)) ?? true
            recordCount = try? store.recordCount(of: exercise)
        }
    }

    /// 記録の件数を読み直す（初めに読めなかったとき）。
    private func reloadRecordCount() {
        guard case .edit(let exercise) = mode else { return }
        recordCount = try? WorkoutStore(context: modelContext).recordCount(of: exercise)
    }

    private func startVariant() {
        creatingVariant = true
    }

    /// 保存する。過去の表示が変わる編集は、確かめてから（confirmed）保存する。
    private func save(confirmed: Bool) {
        let store = WorkoutStore(context: modelContext)
        if let exercise = editing {
            switch store.saveCustomExerciseEdit(exercise, with: draft, confirmed: confirmed) {
            case .saved:
                onSaved(exercise)
                dismiss()
            case .needsConfirmation(let impacts):
                pendingImpacts = impacts
            case .checkFailed:
                // 影響を確かめられなかったので保存していない。入力と元のデータはそのまま
                reloadRecordCount()
                errorMessage = "記録の件数を確認できなかったため、保存していません。入力はそのままです。もう一度お試しください。"
            case .notSaved(.recordTypeLocked):
                recordTypeLocked = true
                draft.recordType = exercise.recordType
                errorMessage = "記録やルーティンで使われているため、記録方式は変えられません。別の種目として作成してください。"
            case .notSaved(.notEditable):
                errorMessage = "標準の種目は編集できません。自作にコピーしてから編集してください。"
            case .notSaved(.invalid(let message)):
                errorMessage = message
            case .notSaved:
                errorMessage = "入力はそのままです。もう一度お試しください。"
            }
        } else {
            if let message = draft.problem { errorMessage = message; return }
            guard let created = store.createCustomExerciseAndSave(draft) else {
                errorMessage = "入力はそのままです。もう一度お試しください。"
                return
            }
            onSaved(created)
            dismiss()
        }
    }
}
