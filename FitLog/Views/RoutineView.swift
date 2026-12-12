import SwiftUI
import SwiftData

/// ルーティン（SPEC.md §3 S07 / S16）。MYリストのみ（公式テンプレートは作らない）。
struct RoutineView: View {
    @Query(sort: \Routine.order) private var routines: [Routine]
    @Query private var routineExercises: [RoutineExercise]
    @Query private var exercises: [Exercise]
    @State private var showCreate = false
    @State private var newRoutineName = ""

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if routines.isEmpty {
                        VStack(spacing: 12) {
                            Text("ルーティンがありません")
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            Text("右上の ＋ からルーティンを作成できます。")
                                .font(.subheadline)
                                .foregroundStyle(Theme.subtext)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List {
                            Section {
                                ForEach(routines) { routine in
                                    routineRow(routine)
                                }
                            } header: {
                                Text("MYルーティンリスト")
                            } footer: {
                                Text("すべて読み込みました")
                            }
                        }
                        .listStyle(.plain)
                    }
                }
                // FAB（新規作成）
                Button(action: { showCreate = true }) {
                    Image(systemName: "plus")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(Theme.primary, in: Circle())
                        .shadow(radius: 4)
                }
                .padding(.trailing, 20)
                .padding(.bottom, 16)
            }
            .background(Theme.background)
            .navigationTitle("ルーティン")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: { showCreate = true }) {
                        Image(systemName: "plus")
                    }
                }
            }
            .alert("ルーティン作成", isPresented: $showCreate) {
                TextField("ルーティン名を入力してください", text: $newRoutineName)
                Button("作成") {}
                Button("キャンセル", role: .cancel) { newRoutineName = "" }
            } message: {
                Text("名前を入力してから、履歴またはメニューから種目を追加します。（S19）")
            }
        }
    }

    private func routineRow(_ routine: Routine) -> some View {
        let items = routineExercises.filter { $0.routineId == routine.id }
        let parts = Array(Set(items.compactMap { item in
            exercises.first { $0.id == item.exerciseId }?.category
        })).sorted { $0.rawValue < $1.rawValue }
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(routine.name)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                HStack(spacing: 6) {
                    Text("\(items.count)種目")
                        .font(.subheadline)
                        .foregroundStyle(Theme.subtext)
                    ForEach(parts, id: \.self) { part in
                        Text(part.tagCharacter)
                            .font(.caption.bold())
                            .foregroundStyle(part.color)
                            .frame(width: 22, height: 22)
                            .background(part.color.opacity(0.15), in: Circle())
                    }
                }
            }
            Spacer()
            // 「…」はアクションシート（編集／コピー／削除）。Phase 3 で実装する。
            Menu {
                Button("編集") {}
                Button("コピー") {}
                Button("削除", role: .destructive) {}
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Theme.primary)
            }
        }
    }
}

#Preview {
    RoutineView()
        .modelContainer(for: [Routine.self, RoutineExercise.self, Exercise.self], inMemory: true)
}
