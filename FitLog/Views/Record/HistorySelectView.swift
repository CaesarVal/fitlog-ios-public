import SwiftUI
import SwiftData

/// S05 履歴から読み込む（SPEC.md §3 S05。S04「以前の履歴から選択」の先）。
/// 完了したセッションを新しい順に並べ、展開して種目を選び、重量・回数ごと今日の記録へコピーする。
/// ルーティン（S19/S20）から開いたときは、選んだ種目をそのときのセットを目標にしてルーティンへ足す。
struct HistorySelectView: View {
    let destination: PickDestination
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigator.self) private var navigator
    @State private var sessions: [HistorySession] = []
    @State private var expanded: Set<UUID> = []
    /// 選んだ種目（選んだ順）。
    @State private var selection: [UUID] = []
    @State private var loadFailed = false
    @State private var saveFailed = false
    /// 一度に出す件数。「さらに表示」で増やす。
    @State private var limit = Self.pageSize
    @State private var hasMore = false

    static let pageSize = 30

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    if loadFailed {
                        LoadFailedView(retry: reload)
                    } else if sessions.isEmpty {
                        Text("まだ完了したトレーニングの記録がありません")
                            .font(.subheadline)
                            .foregroundStyle(Theme.subtext)
                            .padding(.top, 40)
                    }
                    ForEach(sessions) { entry in
                        sessionRow(entry)
                    }
                    if hasMore {
                        Button("さらに表示") {
                            limit += Self.pageSize
                            reload()
                        }
                        .font(.subheadline.bold())
                        .tint(Theme.primary)
                        .padding(.vertical, 8)
                    }
                }
                .padding()
            }
            loadButton
        }
        .background(Theme.background)
        .navigationTitle("履歴から読み込む")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .alert("読み込めませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("選んだ種目はそのままです。もう一度「読み込む」を押してください。")
        }
    }

    /// 一覧から除く記録（追加先のトレーニング）。
    private var excludedId: UUID? {
        if case .workout(let sessionId) = destination { return sessionId }
        return nil
    }

    private func reload() {
        do {
            // 1件多く読んで、続きがあるかを知る
            // トレーニング画面から開いたときは、その記録自身は出さない（自分を自分へ写さない）
            var loaded = try WorkoutStore(context: modelContext).historySessions(limit: limit + 1 + (excludedId == nil ? 0 : 1))
            if let excludedId { loaded.removeAll { $0.id == excludedId } }
            hasMore = loaded.count > limit
            sessions = Array(loaded.prefix(limit))
            loadFailed = false
            // 一覧が変わったら、なくなった種目の選択を外す
            let ids = Set(sessions.flatMap { $0.items.map(\.id) })
            selection.removeAll { !ids.contains($0) }
        } catch {
            sessions = []
            selection = []
            hasMore = false
            loadFailed = true
        }
    }

    // MARK: - 行

    private func sessionRow(_ entry: HistorySession) -> some View {
        let isOpen = expanded.contains(entry.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if isOpen { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
            } label: {
                HStack(spacing: 8) {
                    Text(HistoryText.dateTime(WorkoutStore.sortDate(of: entry.session)))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(Theme.text)
                    ForEach(entry.bodyParts, id: \.self) { part in
                        Text(part.tagCharacter)
                            .font(.caption2.bold())
                            .foregroundStyle(BodyPart.solidTagText)
                            .frame(width: 20, height: 20)
                            .background(part.color, in: Circle())
                    }
                    Spacer()
                    let picked = entry.items.filter { selection.contains($0.id) }.count
                    if picked > 0 {
                        Text("\(picked)件選択")
                            .font(.caption)
                            .foregroundStyle(Theme.accentText)
                    }
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .foregroundStyle(Theme.subtext)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "種目を閉じる" : "種目を開く")

            if isOpen {
                Button("全てチェックする") { checkAll(entry) }
                    .font(.caption.bold())
                    .foregroundStyle(Theme.restResting)
                ForEach(entry.items) { item in
                    itemRow(item)
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func itemRow(_ item: HistoryItem) -> some View {
        let isOn = selection.contains(item.id)
        let usable = item.exercise != nil
        return Button {
            if isOn { selection.removeAll { $0 == item.id } } else { selection.append(item.id) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? Theme.primary : Theme.subtext)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.exercise?.name ?? "（削除された種目）")
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                    Text(setsSummary(item))
                        .font(.caption)
                        .foregroundStyle(Theme.subtext)
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func setsSummary(_ item: HistoryItem) -> String {
        item.sets.sorted { $0.order < $1.order }.enumerated()
            .map { "\($0.offset + 1)セット \(HistoryText.setLine($0.element, recordType: item.exercise?.recordType))" }
            .joined(separator: "  ")
    }

    private func checkAll(_ entry: HistorySession) {
        for item in entry.items where item.exercise != nil && !selection.contains(item.id) {
            selection.append(item.id)
        }
    }

    // MARK: - 読み込む

    private var loadButton: some View {
        Button(action: load) {
            Text(selection.isEmpty ? "読み込む" : "読み込む（\(selection.count)件）")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(Theme.onPrimary)
                .background(selection.isEmpty ? Theme.subtext : Theme.primary, in: RoundedRectangle(cornerRadius: 14))
        }
        .disabled(selection.isEmpty)
        .padding()
        .background(Theme.card)
    }

    private func load() {
        let byId = Dictionary(sessions.flatMap(\.items).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let picked = selection.compactMap { byId[$0] }
        let store = WorkoutStore(context: modelContext)
        switch destination {
        case .session(let day):
            guard let session = store.copyHistoryAndSave(picked, on: day) else {
                saveFailed = true
                return
            }
            navigator.showWorkout(sessionId: session.id)
        case .routine(let id):
            guard store.addHistoryToRoutineAndSave(picked, routineId: id) else {
                saveFailed = true
                return
            }
            navigator.showRoutine(id: id)
        case .workout(let sessionId):
            guard store.copyHistoryAndSave(picked, toSessionId: sessionId) else {
                saveFailed = true
                return
            }
            navigator.returnToWorkout(sessionId: sessionId)
        }
    }
}
