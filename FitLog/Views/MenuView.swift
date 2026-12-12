import SwiftUI
import SwiftData

/// メニュー（SPEC.md §3 S06 / S15）。種目マスタの管理画面。
/// 検索・部位タブ・フィルタ・種目一覧を表示する。実データは catalog.csv のシードから取得する。
struct MenuView: View {
    @Query(sort: \Exercise.sortOrder) private var exercises: [Exercise]
    @State private var searchText = ""
    @State private var selectedCategory: BodyPart?

    private var filteredExercises: [Exercise] {
        exercises.filter { exercise in
            guard !exercise.isHidden else { return false }
            if let category = selectedCategory, exercise.category != category { return false }
            if !searchText.isEmpty, !exercise.name.localizedCaseInsensitiveContains(searchText) {
                return false
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                categoryTabs
                List(filteredExercises) { exercise in
                    HStack(spacing: 12) {
                        // 部位バッジ（1文字・部位色の淡背景）
                        Text(exercise.category.tagCharacter)
                            .font(.caption.bold())
                            .foregroundStyle(exercise.category.color)
                            .frame(width: 28, height: 28)
                            .background(exercise.category.color.opacity(0.15), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exercise.name)
                                .foregroundStyle(Theme.text)
                            Text("\(exercise.tool.displayName) ・ \(exercise.partDetail)")
                                .font(.caption)
                                .foregroundStyle(Theme.subtext)
                        }
                        Spacer()
                        Button(action: { toggleFavorite(exercise) }) {
                            Image(systemName: exercise.isFavorite ? "star.fill" : "star")
                                .foregroundStyle(exercise.isFavorite ? Theme.accent : Theme.subtext)
                        }
                        .buttonStyle(.plain)
                        Button(action: {}) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(Theme.subtext)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.plain)
            }
            .background(Theme.background)
            .navigationTitle("メニュー")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "メニューを検索")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("新規") {}
                }
            }
        }
    }

    private var categoryTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "全て", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }
                ForEach(BodyPart.allCases, id: \.self) { part in
                    categoryChip(title: part.displayName, isSelected: selectedCategory == part) {
                        selectedCategory = part
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func categoryChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Theme.primary : Theme.card, in: Capsule())
                .foregroundStyle(isSelected ? .white : Theme.text)
        }
    }

    private func toggleFavorite(_ exercise: Exercise) {
        exercise.isFavorite.toggle()
    }
}

#Preview {
    MenuView()
        .modelContainer(for: [Exercise.self], inMemory: true)
}
