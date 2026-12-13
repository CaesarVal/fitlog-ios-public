import SwiftUI
import SwiftData

/// S11 種目メニュー（種目ブロックの「…」から。SPEC.md §3 S11）。
/// 項目: スーパーセット追加＞／メニュー交換＞／休憩タイマー（現在値）＞
struct ExerciseMenuSheet: View {
    @Bindable var item: WorkoutExercise
    let exerciseName: String
    let category: BodyPart?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    SupersetPicker(item: item, onDone: { dismiss() })
                } label: {
                    Label(item.supersetGroupId == nil ? "スーパーセット追加" : "スーパーセット",
                          systemImage: "link")
                }
                NavigationLink {
                    ReplaceExercisePicker(item: item, onDone: { dismiss() })
                } label: {
                    Label("メニュー交換", systemImage: "arrow.triangle.2.circlepath")
                }
                NavigationLink {
                    RestTimePicker(item: item, onDone: { dismiss() })
                } label: {
                    HStack {
                        Label("休憩タイマー", systemImage: "timer")
                        Spacer()
                        Text(TimeFormat.minutesSeconds(item.restSec))
                            .monospacedDigit()
                            .foregroundStyle(Theme.subtext)
                    }
                }
            }
            .themedListBackground()
            .navigationTitle(exerciseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        if let category {
                            Text(category.tagCharacter)
                                .font(.caption.bold())
                                .foregroundStyle(category.textColor)
                                .frame(width: 22, height: 22)
                                .background(category.color.opacity(Theme.tagBackgroundOpacity), in: RoundedRectangle(cornerRadius: 5))
                        }
                        Text(exerciseName).font(.headline)
                    }
                    .accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("閉じる")
                }
            }
        }
    }
}

/// 同じトレーニングの別の種目を選んでスーパーセットにする。組に入っていれば解除もできる。
private struct SupersetPicker: View {
    let item: WorkoutExercise
    let onDone: () -> Void
    @Environment(\.modelContext) private var modelContext
    @Query private var siblings: [WorkoutExercise]
    @Query private var masters: [Exercise]
    @State private var saveFailed = false

    init(item: WorkoutExercise, onDone: @escaping () -> Void) {
        self.item = item
        self.onDone = onDone
        let sessionId = item.sessionId
        _siblings = Query(filter: #Predicate<WorkoutExercise> { $0.sessionId == sessionId }, sort: \WorkoutExercise.order)
    }

    private func name(of other: WorkoutExercise) -> String {
        masters.first { $0.id == other.exerciseId }?.name ?? "（不明な種目）"
    }

    var body: some View {
        List {
            let others = siblings.filter { $0.id != item.id }
            if others.isEmpty {
                Text("このトレーニングにほかの種目がありません")
                    .foregroundStyle(Theme.subtext)
            }
            Section {
                ForEach(others) { other in
                    Button {
                        run { $0.addSupersetAndSave(item, with: other) }
                    } label: {
                        HStack {
                            Text(name(of: other)).foregroundStyle(Theme.text)
                            Spacer()
                            if let group = item.supersetGroupId, other.supersetGroupId == group {
                                Image(systemName: "link").foregroundStyle(Theme.primary)
                                    .accessibilityLabel("スーパーセット中")
                            }
                        }
                    }
                }
            } footer: {
                Text("選んだ種目と交互に行う組にします。")
            }
            if item.supersetGroupId != nil {
                Button("スーパーセットを解除", role: .destructive) {
                    run { $0.removeSupersetAndSave(item) }
                }
            }
        }
        .themedListBackground()
        .navigationTitle("スーパーセット")
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
    }

    private func run(_ action: (WorkoutStore) -> Bool) {
        if action(WorkoutStore(context: modelContext)) { onDone() } else { saveFailed = true }
    }
}

/// 種目を入れ替える（セットはそのまま、休憩時間は新しい種目の初期値）。
private struct ReplaceExercisePicker: View {
    let item: WorkoutExercise
    let onDone: () -> Void
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Exercise.sortOrder) private var exercises: [Exercise]
    @State private var search = ""
    @State private var saveFailed = false
    /// 種目の情報を読めない・確認したあとで状態が変わったため、交換しなかった。
    @State private var aborted = false
    /// 入力済みのセットがあるときの確認（交換先と、セットへの影響）。
    @State private var pending: (exercise: Exercise, effect: WorkoutStore.ReplaceEffect)?

    var body: some View {
        List(MenuFilter.apply(exercises, search: search, category: nil, favoritesOnly: false)
            .filter { $0.id != item.exerciseId }) { exercise in
            Button { choose(exercise) } label: {
                HStack {
                    Text(exercise.category.tagCharacter)
                        .font(.caption.bold())
                        .foregroundStyle(exercise.category.textColor)
                    Text(exercise.name).foregroundStyle(Theme.text)
                    Spacer()
                    Text(exercise.recordType.displayName)
                        .font(.caption)
                        .foregroundStyle(Theme.subtext)
                }
            }
        }
        .themedListBackground()
        .searchable(text: $search, prompt: "メニューを検索")
        .navigationTitle("メニュー交換")
        .confirmationDialog(
            "\(pending?.exercise.name ?? "")に交換しますか？",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible
        ) {
            Button("交換する", role: .destructive) {
                if let pending { replace(with: pending.exercise, expected: pending.effect) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            if let pending { Text(ReplaceText.message(pending.effect, to: pending.exercise.name)) }
        }
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
        .alert("交換しませんでした", isPresented: $aborted) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("種目の情報を読み込めなかったか、確認したあとで記録が変わりました。入力はそのままです。もう一度お試しください。")
        }
    }

    /// 入力前の空のセットだけなら、そのまま交換する。入力済み・完了済みのセットがあれば確認する。
    private func choose(_ exercise: Exercise) {
        guard let effect = try? WorkoutStore(context: modelContext).replaceEffect(item, with: exercise) else {
            aborted = true
            return
        }
        if effect == .untouched { replace(with: exercise, expected: .untouched) } else { pending = (exercise, effect) }
    }

    /// 確認した影響のとおりのときだけ交換する（違えば何も変えずに知らせる）。
    private func replace(with exercise: Exercise, expected: WorkoutStore.ReplaceEffect) {
        switch WorkoutStore(context: modelContext).replaceExerciseAndSave(item, with: exercise, expected: expected) {
        case .replaced: onDone()
        case .aborted: aborted = true
        case .saveFailed: saveFailed = true
        }
    }
}

/// メニュー交換の確認文（今のセットがどうなるか）。
enum ReplaceText {
    static func message(_ effect: WorkoutStore.ReplaceEffect, to name: String) -> String {
        switch effect {
        case .untouched:
            return ""
        case .keepsSets(let count):
            return "入力済みのセット\(count)件（完了済みを含む）は、そのまま\(name)の記録になります。"
        case .clearsSets(let count):
            return "\(name)は記録の形が違うため、入力済みのセット\(count)件の値と完了を消します（セットの数は残します）。"
        }
    }
}

/// この種目の休憩時間を選ぶ（30秒刻み）。
private struct RestTimePicker: View {
    let item: WorkoutExercise
    let onDone: () -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var saveFailed = false

    var body: some View {
        List(RestOptions.seconds, id: \.self) { seconds in
            Button {
                if WorkoutStore(context: modelContext).setRestAndSave(item, seconds: seconds) {
                    onDone()
                } else {
                    saveFailed = true
                }
            } label: {
                HStack {
                    Text(seconds == 0 ? "なし" : TimeFormat.minutesSeconds(seconds))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if item.restSec == seconds {
                        Image(systemName: "checkmark").foregroundStyle(Theme.primary)
                    }
                }
            }
        }
        .themedListBackground()
        .navigationTitle("休憩タイマー")
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
    }
}
