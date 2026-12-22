import SwiftUI

/// 記録の入れ替えを元に戻しきれなかったときだけ出す画面（2026-12-18 レビュー修正）。
/// 半端な記録を開くと、続きから戻すときに取り違えるので、通常の画面は出さない。
/// 「もう一度復旧する」で、止まったところから元に戻す（何度押しても同じところへ着く）。
struct StoreRecoveryView: View {
    @State private var status: Status = .blocked

    enum Status: Equatable {
        case blocked
        case stillBlocked
        case recovered
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: status == .recovered ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 44))
                .foregroundStyle(Theme.text)
                .accessibilityHidden(true)
            Text(Self.title(status))
                .font(.title3.bold())
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            Text(Self.message(status))
                .font(.body)
                .foregroundStyle(Theme.subtext)
                .multilineTextAlignment(.center)
            if status != .recovered {
                Button("もう一度復旧する") {
                    status = Self.status(after: StoreImport.recoverIfNeeded())
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 「もう一度復旧する」の結果。途中経過がなくなっていれば（nil）、復旧は済んでいる。
    static func status(after result: StoreImport.ApplyResult?) -> Status {
        result == .recoveryIncomplete ? .stillBlocked : .recovered
    }

    static func title(_ status: Status) -> String {
        status == .recovered ? "記録を元に戻しました" : "記録の復旧が終わっていません"
    }

    static func message(_ status: Status) -> String {
        switch status {
        case .blocked:
            return "前回の記録の入れ替えを、元に戻しきれませんでした。記録を守るため、いまは記録を開いていません。今の記録も読み込む記録も消していません。「もう一度復旧する」を押すか、アプリを開き直すと、続きから元に戻します。"
        case .stillBlocked:
            return "まだ元に戻せませんでした。今の記録も読み込む記録も消していません。少し待ってから、もう一度お試しください。"
        case .recovered:
            return "アプリを完全に終了してから開き直してください（アプリの切り替え画面で上へスワイプして終了します）。"
        }
    }
}
