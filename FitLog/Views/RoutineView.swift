import SwiftUI
import SwiftData

/// S16 ルーティン（タブ）＝ MYルーティンリスト（SPEC.md §3 S07/S16）。公式テンプレートは作らない。
/// カードを押すと編集（S20）、「…」は 編集／コピー／削除／キャンセル。＋と右下の FAB から作成（S19）。
struct RoutineView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var navigator = AppNavigator()
    @State private var summaries: [RoutineSummary] = []
    @State private var loadFailed = false
    @State private var actionTarget: RoutineSummary?
    @State private var deleteTarget: RoutineSummary?
    @State private var errorMessage: String?

    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        NavigationStack(path: $navigator.path) {
            ZStack(alignment: .bottomTrailing) {
                content
                Button { navigator.push(.routineCreate) } label: {
                    Image(systemName: "plus")
                        .font(.title2.bold())
                        .foregroundStyle(Theme.onPrimary)
                        .frame(width: 56, height: 56)
                        .background(Theme.primary, in: Circle())
                        .shadow(radius: 4)
                }
                .accessibilityLabel("ルーティンを作成")
                .padding(.trailing, 20)
                .padding(.bottom, 16)
            }
            .background(Theme.background)
            .navigationTitle("ルーティン")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { navigator.push(.routineCreate) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("ルーティンを作成")
                }
            }
            .navigationDestination(for: AppRoute.self) { $0.destination }
        }
        .environment(navigator)
        .onAppear(perform: reload)
        .onChange(of: navigator.path.count) { _, count in
            if count == 0 { reload() }
        }
        .confirmationDialog(actionTarget?.routine.name ?? "", isPresented: Binding(
            get: { actionTarget != nil }, set: { if !$0 { actionTarget = nil } }), titleVisibility: .visible) {
            if let target = actionTarget {
                Button("編集") { navigator.push(.routineEdit(routineId: target.id)) }
                Button("コピー") { copy(target) }
                Button("削除", role: .destructive) { deleteTarget = target }
            }
            Button("キャンセル", role: .cancel) {}
        }
        .alert("「\(deleteTarget?.routine.name ?? "")」を削除しますか？", isPresented: Binding(
            get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
            Button("削除する", role: .destructive) {
                if let target = deleteTarget { delete(target) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("ルーティンの種目と目標セットも削除されます。過去のトレーニング記録は消えません。")
        }
        .alert("保存できませんでした", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        if loadFailed {
            LoadFailedView(retry: reload)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if summaries.isEmpty {
            VStack(spacing: 12) {
                Text("ルーティンがありません")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Text("＋ からルーティンを作成できます。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.subtext)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                Section {
                    ForEach(summaries) { summary in
                        RoutineCard(summary: summary, onMenu: { actionTarget = summary })
                            .contentShape(Rectangle())
                            .onTapGesture { navigator.push(.routineEdit(routineId: summary.id)) }
                    }
                } header: {
                    Text("MYルーティンリスト")
                } footer: {
                    Text("すべて読み込みました")
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 80)
                }
            }
            .themedListBackground()
            .listStyle(.plain)
        }
    }

    private func reload() {
        do {
            summaries = try store.routineSummaries()
            loadFailed = false
        } catch {
            summaries = []
            loadFailed = true
        }
    }

    private func copy(_ target: RoutineSummary) {
        if store.copyRoutineAndSave(target.routine) == nil {
            errorMessage = "ルーティンをコピーできませんでした。もう一度お試しください。"
        }
        reload()
    }

    private func delete(_ target: RoutineSummary) {
        if !store.deleteRoutineAndSave(target.routine) {
            errorMessage = "ルーティンを削除できませんでした。もう一度お試しください。"
        }
        reload()
    }
}

/// ルーティンのカード（名前、種目数、部位タグ、右上の「…」）。S16 と S07 で使う。
struct RoutineCard: View {
    let summary: RoutineSummary
    var onMenu: (() -> Void)?

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(summary.routine.name)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                HStack(spacing: 6) {
                    Text("\(summary.exerciseCount)種目")
                        .font(.subheadline)
                        .foregroundStyle(Theme.subtext)
                    ForEach(summary.bodyParts, id: \.self) { part in
                        Text(part.tagCharacter)
                            .font(.caption.bold())
                            .foregroundStyle(part.textColor)
                            .frame(width: 22, height: 22)
                            .background(part.color.opacity(Theme.tagBackgroundOpacity), in: Circle())
                            .accessibilityLabel(part.displayName)
                    }
                }
            }
            Spacer()
            if let onMenu {
                Button(action: onMenu) {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Theme.primary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(summary.routine.name)のメニュー")
            }
        }
        .padding(.vertical, 6)
    }
}

#Preview {
    RoutineView()
        .modelContainer(for: [Routine.self, RoutineExercise.self, Exercise.self], inMemory: true)
}
