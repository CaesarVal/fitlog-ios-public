import SwiftUI
import SwiftData
import UIKit

/// S06 メニューから選択（SPEC.md §3 S06）。
/// 検索・部位タブ・お気に入りで絞り込み、複数の種目にチェックを付けて「メニューを追加する」。
/// 追加すると、その日の予定のセッションに選んだ順で入り、トレーニング編集（S08）へ進む。
/// ルーティン（S19/S20）から開いたときは、選んだ種目をルーティンの末尾に足してルーティン編集へ戻る。
struct MenuSelectView: View {
    let destination: PickDestination
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigator.self) private var navigator
    @Query(sort: \Exercise.sortOrder) private var exercises: [Exercise]

    @State private var searchText = ""
    @State private var selectedCategory: BodyPart?
    @State private var favoritesOnly = false
    /// チェックを付けた順。
    @State private var selection: [UUID] = []
    @State private var usageCounts: [UUID: Int] = [:]
    @State private var saveFailed = false
    @State private var showCreate = false

    private var filtered: [Exercise] {
        MenuFilter.apply(exercises, search: searchText, category: selectedCategory, favoritesOnly: favoritesOnly)
    }

    var body: some View {
        VStack(spacing: 0) {
            categoryTabs
            filterChips
            List(filtered) { exercise in
                row(exercise)
            }
            .themedListBackground()
            .listStyle(.plain)
            bottomBar
        }
        .background(Theme.background)
        .navigationTitle("メニューから選択")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "メニューを検索")
        .task { usageCounts = WorkoutStore(context: modelContext).usageCounts() }
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("選んだ種目はそのままです。もう一度「メニューを追加する」を押してください。")
        }
    }

    // MARK: - 部位タブ（全10カテゴリー）

    private var categoryTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("全て", isOn: selectedCategory == nil) { selectedCategory = nil }
                ForEach(BodyPart.allCases, id: \.self) { part in
                    chip(part.displayName, isOn: selectedCategory == part) { selectedCategory = part }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private var filterChips: some View {
        HStack(spacing: 8) {
            chip("お気に入り", isOn: favoritesOnly) { favoritesOnly.toggle() }
            Spacer()
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isOn ? Theme.primary : Theme.card, in: Capsule())
                .foregroundStyle(isOn ? Theme.onPrimary : Theme.text)
        }
        .buttonStyle(.pressable)
    }

    // MARK: - 種目行

    private func row(_ exercise: Exercise) -> some View {
        let isSelected = selection.contains(exercise.id)
        return HStack(spacing: 12) {
            // 行は押した瞬間に反応するボタンにする（指を離すまで無反応にしない）。お気に入りの星は別のボタン
            Button { toggle(exercise) } label: {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .contentTransition(.symbolEffect(.replace))
                        .font(.title3)
                        .foregroundStyle(isSelected ? Theme.primary : Theme.subtext)
                    ExerciseThumbnail(exercise: exercise)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.name)
                            .foregroundStyle(Theme.text)
                        Text("\(usageCounts[exercise.id] ?? 0)回")
                            .font(.caption)
                            .foregroundStyle(Theme.subtext)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.pressable(scale: 0.98))
            Button { exercise.isFavorite.toggle() } label: {
                Image(systemName: exercise.isFavorite ? "star.fill" : "star")
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(exercise.isFavorite ? Theme.accent : Theme.subtext)
            }
            .buttonStyle(.pressable(scale: 0.85))
            .accessibilityLabel(exercise.isFavorite ? "お気に入りを外す" : "お気に入りに追加")
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 下部ボタン

    private var bottomBar: some View {
        HStack(spacing: 12) {
            // 自作種目を作成する（S15 と同じフォーム）。作った種目は選択に加える
            Button { showCreate = true } label: {
                Text("新規")
                    .font(.subheadline.bold())
                    .frame(width: 88, height: 48)
                    .foregroundStyle(Theme.primary)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.primary, lineWidth: 1.5))
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("自作種目を作成")
            .sheet(isPresented: $showCreate) {
                CustomExerciseForm(mode: .create) { created in
                    if !selection.contains(created.id) { selection.append(created.id) }
                }
            }

            Button(action: addSelected) {
                Text(selection.isEmpty ? "メニューを追加する" : "メニューを追加する（\(selection.count)）")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.onPrimary)
                    .background(selection.isEmpty ? Theme.subtext : Theme.primary,
                                in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.pressable)
            .disabled(selection.isEmpty)
        }
        .padding()
        .background(Theme.card)
    }

    private func toggle(_ exercise: Exercise) {
        if let index = selection.firstIndex(of: exercise.id) {
            selection.remove(at: index)
        } else {
            selection.append(exercise.id)
        }
    }

    private func addSelected() {
        let byId = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })
        let chosen = selection.compactMap { byId[$0] }
        guard !chosen.isEmpty else { return }
        let store = WorkoutStore(context: modelContext)
        switch destination {
        case .session(let day):
            guard let session = store.addExercisesAndSave(chosen, on: day) else {
                // 追加しかけた種目だけを取り消し、選択は残して再試行できるようにする
                saveFailed = true
                return
            }
            navigator.showWorkout(sessionId: session.id)
        case .routine(let id):
            guard store.addExercisesToRoutineAndSave(chosen, routineId: id) else {
                saveFailed = true
                return
            }
            navigator.showRoutine(id: id)
        case .workout(let sessionId):
            guard store.addExercisesAndSave(chosen, toSessionId: sessionId) else {
                saveFailed = true
                return
            }
            navigator.returnToWorkout(sessionId: sessionId)
        }
    }
}

/// S06・S15 の絞り込み（非表示の種目は出さない）。
enum MenuFilter {
    static func apply(_ exercises: [Exercise], search: String, category: BodyPart?, favoritesOnly: Bool) -> [Exercise] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return exercises.filter { exercise in
            guard !exercise.isHidden else { return false }
            if let category, exercise.category != category { return false }
            if favoritesOnly, !exercise.isFavorite { return false }
            if !query.isEmpty, !exercise.name.localizedCaseInsensitiveContains(query) { return false }
            return true
        }
    }
}

/// 種目のサムネイル。素材（`<カタログID>_thumb.jpg`）がなければ部位バッジで代用する（§7）。
struct ExerciseThumbnail: View {
    let exercise: Exercise
    var size: CGFloat = 44

    var body: some View {
        if let url = AnimationAssets.thumbnailURL(for: exercise.catalogId),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            Text(exercise.category.tagCharacter)
                .font(.caption.bold())
                .foregroundStyle(exercise.category.textColor)
                .frame(width: size, height: size)
                .background(exercise.category.color.opacity(Theme.tagBackgroundOpacity), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
