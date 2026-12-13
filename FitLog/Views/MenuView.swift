import SwiftUI
import SwiftData

/// S15 メニュー（タブ）（SPEC.md §3 S15、本人確定の A案）。種目マスタの管理画面。
/// 検索・部位タブ・絞り込み（全て／お気に入り／自作／非表示）。行を押すと種目の操作、(i) で種目詳細（S10）。
/// - 自作種目: 編集・お気に入り・非表示
/// - 標準種目: お気に入り・非表示・自作へのコピー（編集はできない）
struct MenuView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Exercise.sortOrder) private var exercises: [Exercise]
    @State private var searchText = ""
    @State private var selectedCategory: BodyPart?
    @State private var filter = MenuListFilter.all
    @State private var showCreate = false
    @State private var actionTarget: Exercise?
    @State private var editTarget: Exercise?
    @State private var detailTarget: Exercise?
    @State private var errorMessage: String?

    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                categoryTabs
                filterChips
                List(filter.apply(exercises, search: searchText, category: selectedCategory)) { exercise in
                    row(exercise)
                        .contentShape(Rectangle())
                        .onTapGesture { actionTarget = exercise }
                }
                .themedListBackground()
                .listStyle(.plain)
                .overlay {
                    if filter.apply(exercises, search: searchText, category: selectedCategory).isEmpty {
                        Text(emptyText)
                            .font(.subheadline)
                            .foregroundStyle(Theme.subtext)
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("メニュー")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "メニューを検索")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("新規") { showCreate = true }
                        .accessibilityLabel("自作種目を作成")
                }
            }
            .sheet(isPresented: $showCreate) {
                CustomExerciseForm(mode: .create)
            }
            .sheet(item: $editTarget) { exercise in
                CustomExerciseForm(mode: .edit(exercise))
            }
            .sheet(item: $detailTarget) { exercise in
                ExerciseDetailSheet(exercise: exercise)
            }
            .confirmationDialog(actionTarget?.name ?? "", isPresented: Binding(
                get: { actionTarget != nil }, set: { if !$0 { actionTarget = nil } }), titleVisibility: .visible) {
                if let target = actionTarget { actions(for: target) }
                Button("キャンセル", role: .cancel) {}
            } message: {
                if let target = actionTarget {
                    Text(target.isCustom ? "自作種目" : "標準の種目（編集はできません。自作にコピーすると編集できます）")
                }
            }
            .alert("保存できませんでした", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    @ViewBuilder
    private func actions(for exercise: Exercise) -> some View {
        if exercise.isCustom {
            Button("編集") { editTarget = exercise }
        }
        Button(exercise.isFavorite ? "お気に入りを外す" : "お気に入りに追加") {
            if !store.toggleFavoriteAndSave(exercise) { errorMessage = "お気に入りを保存できませんでした。もう一度お試しください。" }
        }
        if !exercise.isCustom {
            Button("自作にコピー") {
                if let copy = store.copyToCustomAndSave(exercise) {
                    editTarget = copy
                } else {
                    errorMessage = "コピーできませんでした。もう一度お試しください。"
                }
            }
        }
        if exercise.isHidden {
            Button("メニューに戻す") {
                if !store.unhideAndSave(exercise) { errorMessage = "保存できませんでした。もう一度お試しください。" }
            }
        } else {
            Button("メニューリストから非表示にする", role: .destructive) {
                if !store.hideAndSave(exercise) { errorMessage = "保存できませんでした。もう一度お試しください。" }
            }
        }
    }

    private var emptyText: String {
        switch filter {
        case .custom: return "自作種目はまだありません。右上の「新規」から作成できます。"
        case .hidden: return "非表示の種目はありません。"
        case .favorites: return "お気に入りの種目はありません。"
        case .all: return "該当する種目がありません。"
        }
    }

    private func row(_ exercise: Exercise) -> some View {
        HStack(spacing: 12) {
            Text(exercise.category.tagCharacter)
                .font(.caption.bold())
                .foregroundStyle(exercise.category.textColor)
                .frame(width: 28, height: 28)
                .background(exercise.category.color.opacity(Theme.tagBackgroundOpacity), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(exercise.name)
                        .foregroundStyle(Theme.text)
                    if exercise.isCustom {
                        Text("自作")
                            .font(.caption2.bold())
                            .foregroundStyle(Theme.primary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.primary.opacity(0.12), in: Capsule())
                    }
                }
                Text([exercise.tool.displayName, exercise.partDetail].filter { !$0.isEmpty }.joined(separator: " ・ "))
                    .font(.caption)
                    .foregroundStyle(Theme.subtext)
            }
            Spacer()
            Button {
                if !store.toggleFavoriteAndSave(exercise) { errorMessage = "お気に入りを保存できませんでした。もう一度お試しください。" }
            } label: {
                Image(systemName: exercise.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(exercise.isFavorite ? Theme.accent : Theme.subtext)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(exercise.isFavorite ? "お気に入りを外す" : "お気に入りに追加")
            Button { detailTarget = exercise } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(Theme.subtext)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("種目の詳細")
        }
    }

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
            chip("お気に入り", isOn: filter == .favorites) { filter = filter == .favorites ? .all : .favorites }
            chip("自作", isOn: filter == .custom) { filter = filter == .custom ? .all : .custom }
            chip("非表示", isOn: filter == .hidden) { filter = filter == .hidden ? .all : .hidden }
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
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

#Preview {
    MenuView()
        .modelContainer(for: [Exercise.self], inMemory: true)
}
