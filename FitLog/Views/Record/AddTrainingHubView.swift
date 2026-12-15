import SwiftUI

/// S04 種目追加ハブ（SPEC.md §3 S04）。「○月○日 トレーニング」。
/// 「トレーニング記録」カードに2ボタン、その下に「ルーティンから選択」カード。
/// 参考アプリの「おすすめトレーニング配信中！」はテンプレート前提のため付けない（§3 S07）。
struct AddTrainingHubView: View {
    let day: Date
    @Environment(AppNavigator.self) private var navigator

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("トレーニング記録")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    HStack(spacing: 12) {
                        Button { navigator.push(.historySelect(day: day)) } label: {
                            Text("以前の履歴から選択")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(Theme.primary)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.primary, lineWidth: 1.5))
                        }
                        .buttonStyle(.pressable)

                        Button { navigator.push(.menuSelect(day: day)) } label: {
                            Text("メニューから選択")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(Theme.onPrimary)
                                .background(Theme.primary, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding()
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))

                // S07 ルーティンから選択
                Button { navigator.push(.routineSelect(day: day)) } label: {
                HStack {
                    Text("ルーティンから選択")
                        .font(.subheadline.bold())
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(Theme.onPrimary)
                        .frame(width: 28, height: 28)
                        .background(Theme.accent, in: Circle())
                }
                .padding()
                .background(Theme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 20))
                }
                // 大きなカードなので縮みは控えめに
                .buttonStyle(.pressable(scale: 0.98))
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle(AppRoute.dayTitle(day, suffix: " トレーニング"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
