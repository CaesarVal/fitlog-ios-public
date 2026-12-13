import SwiftUI
import SwiftData

/// S12 最近の記録モーダル（SPEC.md §3 S12。S08/S09 の種目ブロックの「最近の記録」から開く）。
/// その種目の過去の記録を新しい順に1件ずつ見せ、＜ で過去へ遡る。「この記録を読み込む」で今のセットを置き換える。
struct RecentRecordSheet: View {
    let item: WorkoutExercise
    let exerciseName: String
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var records: [RecentRecord] = []
    @State private var index = 0
    @State private var loadFailed = false
    @State private var saveFailed = false
    @State private var confirmReplace = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 16) {
                        if loadFailed {
                            LoadFailedView(retry: reload)
                        } else if records.isEmpty {
                            Text("この種目の過去の記録はまだありません")
                                .font(.subheadline)
                                .foregroundStyle(Theme.subtext)
                                .padding(.top, 40)
                        } else {
                            navigatorRow
                            recordCard(records[index])
                        }
                    }
                    .padding()
                }
                if !records.isEmpty {
                    loadButton
                }
            }
            .background(Theme.background)
            .navigationTitle("\(exerciseName)記録")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("閉じる")
                }
            }
        }
        .onAppear(perform: reload)
        .confirmationDialog("今のセットの入力が置き換わります。読み込みますか？", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("読み込む", role: .destructive, action: load)
            Button("キャンセル", role: .cancel) {}
        }
        .alert("読み込めませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("今のセットはそのままです。もう一度お試しください。")
        }
    }

    private func reload() {
        do {
            records = try WorkoutStore(context: modelContext).recentRecords(exerciseId: item.exerciseId, excluding: item.sessionId)
            index = min(index, max(0, records.count - 1))
            loadFailed = false
        } catch {
            records = []
            loadFailed = true
        }
    }

    /// 前回日時と、＜（過去へ）／＞（新しい方へ）。
    private var navigatorRow: some View {
        let date = WorkoutStore.sortDate(of: records[index].session)
        return HStack {
            Button { index += 1 } label: { Image(systemName: "chevron.left") }
                .disabled(index >= records.count - 1)
                .accessibilityLabel("前の記録")
            Spacer()
            Text("\(HistoryText.dateTime(date))（\(HistoryText.daysAgo(date))）")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(Theme.text)
            Spacer()
            Button { index -= 1 } label: { Image(systemName: "chevron.right") }
                .disabled(index == 0)
                .accessibilityLabel("次の記録")
        }
        .tint(Theme.primary)
    }

    private func recordCard(_ record: RecentRecord) -> some View {
        let entry = record.entry
        let recordType = entry.exercise?.recordType
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("総ボリューム \(Calculations.formatKg(entry.volumeKg)) kg")
                Spacer()
                Text("消費カロリー \(Int(entry.kcal.rounded())) kcal")
            }
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            Divider()
            ForEach(Array(entry.sets.sorted { $0.order < $1.order }.enumerated()), id: \.element.id) { offset, set in
                HStack {
                    Text("\(offset + 1)")
                        .frame(width: 24, alignment: .leading)
                        .foregroundStyle(Theme.subtext)
                    Text(HistoryText.setLine(set, recordType: recordType))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if set.isCompleted {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.accent)
                    }
                }
                .font(.subheadline.monospacedDigit())
            }
            if !entry.item.memo.isEmpty {
                Text("メモ: \(entry.item.memo)")
                    .font(.caption)
                    .foregroundStyle(Theme.subtext)
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private var loadButton: some View {
        Button {
            // 入力前の空のセットだけなら、そのまま置き換える。入力済み（未完了を含む）なら確認する。
            let current = try? WorkoutStore(context: modelContext).fetchSets(of: item)
            if let current, WorkoutStore.isUntouched(current) { load() } else { confirmReplace = true }
        } label: {
            Text("この記録を読み込む")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(Theme.onPrimary)
                .background(Theme.primary, in: RoundedRectangle(cornerRadius: 14))
        }
        .padding()
        .background(Theme.card)
    }

    private func load() {
        guard records.indices.contains(index),
              WorkoutStore(context: modelContext).loadRecentAndSave(records[index], into: item) else {
            saveFailed = true
            return
        }
        dismiss()
    }
}
