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
    @State private var recordTypeLocked = false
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
                            if let value = Double(text.replacingOccurrences(of: ",", with: ".")) { draft.mets = value }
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
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(draft.problem != nil || Double(metsText.replacingOccurrences(of: ",", with: ".")) == nil)
                }
            }
            .alert("保存できませんでした", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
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
            metsText = NumberText.trimmed(exercise.mets, fractionDigits: 1)
            recordTypeLocked = (try? WorkoutStore(context: modelContext).isRecordTypeLocked(exercise)) ?? true
        }
    }

    private func startVariant() {
        creatingVariant = true
    }

    private func save() {
        let store = WorkoutStore(context: modelContext)
        if let exercise = editing {
            switch store.updateCustomExerciseAndSave(exercise, with: draft) {
            case .updated:
                onSaved(exercise)
                dismiss()
            case .recordTypeLocked:
                recordTypeLocked = true
                draft.recordType = exercise.recordType
                errorMessage = "記録やルーティンで使われているため、記録方式は変えられません。別の種目として作成してください。"
            case .notEditable:
                errorMessage = "標準の種目は編集できません。自作にコピーしてから編集してください。"
            case .invalid(let message):
                errorMessage = message
            case .saveFailed:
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
