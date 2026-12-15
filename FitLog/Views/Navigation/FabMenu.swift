import SwiftUI

/// FAB の3項目（SPEC.md §3 S02）。上から順に並ぶ。
enum FabMenuItem: CaseIterable, Identifiable {
    case todayRecords
    case recordTraining
    case recordBody

    var id: Self { self }

    var title: String {
        switch self {
        case .todayRecords: return "本日の記録を見る"
        case .recordTraining: return "トレーニングを記録"
        case .recordBody: return "カラダを記録"
        }
    }

    var systemImage: String {
        switch self {
        case .todayRecords: return "list.bullet.rectangle"
        case .recordTraining: return "dumbbell"
        case .recordBody: return "figure.stand"
        }
    }
}

/// 右下の FAB（＋）と、開いたときの S02 オーバーレイ。
/// 開くと背景を暗くし、右下に縦並びの3項目（白丸アイコン付き）と × を出す。
/// 項目は FAB から広がり、閉じると FAB へ縮んで戻る。開閉はばねで、途中でもう一度押せば向きを変える（TouchFeel）。
struct FabMenu: View {
    @Binding var isOpen: Bool
    let onSelect: (FabMenuItem) -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if isOpen {
                Color.black.opacity(Theme.scrimOpacity)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .trailing, spacing: 14) {
                if isOpen {
                    ForEach(FabMenuItem.allCases) { item in
                        Button {
                            close()
                            onSelect(item)
                        } label: {
                            HStack(spacing: 12) {
                                Text(item.title)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(Theme.onScrim)
                                Image(systemName: item.systemImage)
                                    .font(.body)
                                    .foregroundStyle(Theme.primary)
                                    .frame(width: 44, height: 44)
                                    .background(Theme.card, in: Circle())
                            }
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel(item.title)
                        .transition(.scale(scale: 0.4, anchor: .bottomTrailing).combined(with: .opacity))
                    }
                }

                Button {
                    withAnimation(TouchFeel.reveal) { isOpen.toggle() }
                } label: {
                    Image(systemName: isOpen ? "xmark" : "plus")
                        .contentTransition(.symbolEffect(.replace))
                        .font(.title2.bold())
                        .foregroundStyle(Theme.onPrimary)
                        .frame(width: 56, height: 56)
                        .background(Theme.primary, in: Circle())
                        .shadow(radius: 4)
                }
                .buttonStyle(.pressable(scale: 0.92))
                .accessibilityLabel(isOpen ? "閉じる" : "記録する")
            }
            .padding(.trailing, 20)
            .padding(.bottom, 16)
        }
    }

    private func close() {
        withAnimation(TouchFeel.reveal) { isOpen = false }
    }
}

extension FabMenuItem {
    /// 項目を押したときの行き先（SPEC.md §2、§3 S25、§5 中断復帰）。
    /// - 本日の記録を見る → S25（今日）。S13 へは S25 のカードから進む
    /// - トレーニングを記録 → 実施中のセッションがあれば S09 の続き、なければ S04（今日）
    /// - カラダを記録 → S03
    /// 実施中のセッションの取得結果から行き先を決める。「トレーニングを記録」は取得に失敗したら
    /// .failed（新しい記録へ進まず、再試行を促す）。ほかの項目は取得結果を使わない。
    func decide(today: Date, active: Result<UUID?, Error>) -> ResumeDecision {
        switch (self, active) {
        case (.recordTraining, .failure): return .failed
        case (_, .success(let id)): return .open(route(today: today, activeSessionId: id))
        case (_, .failure): return .open(route(today: today, activeSessionId: nil))
        }
    }

    func route(today: Date, activeSessionId: UUID?) -> AppRoute {
        switch self {
        case .todayRecords:
            return .dailyRecords(day: today)
        case .recordTraining:
            if let activeSessionId { return .workout(sessionId: activeSessionId) }
            return .addTraining(day: today)
        case .recordBody:
            return .bodyRecord
        }
    }
}
