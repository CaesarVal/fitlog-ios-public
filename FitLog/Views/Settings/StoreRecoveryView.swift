import SwiftUI

/// 記録の入れ替えで、通常の記録を開かずに止まったときだけ出す画面（2026-12-18・12-22 レビュー修正）。
/// - 元に戻しきれなかった（recoveryIncomplete）: 半端な記録を開くと、続きから戻すときに取り違える
/// - 読み込む記録を保留にできなかった（holdIncomplete）: このまま記録を開くと、次の起動で準備が自動で入れ替わり、
///   その間に付けた記録が隠れる
/// 「もう一度試す」で、止まったところから続ける（何度押しても同じところへ着く）。
struct StoreRecoveryView: View {
    let kind: StoreImport.ApplyResult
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
            Text(Self.title(status, kind: kind))
                .font(.title3.bold())
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            Text(Self.message(status, kind: kind))
                .font(.body)
                .foregroundStyle(Theme.subtext)
                .multilineTextAlignment(.center)
            if status != .recovered {
                Button("もう一度試す") {
                    status = Self.status(after: StoreImport.resumeBlocked())
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 「もう一度試す」の結果。まだ止める理由が残っていれば stillBlocked、なくなれば（nil を含む）recovered。
    static func status(after result: StoreImport.ApplyResult?) -> Status {
        switch result {
        case .recoveryIncomplete?, .holdIncomplete?: return .stillBlocked
        default: return .recovered
        }
    }

    static func title(_ status: Status, kind: StoreImport.ApplyResult) -> String {
        if status == .recovered { return "記録を守る準備ができました" }
        return kind == .holdIncomplete ? "記録の読み込みを保留にできませんでした" : "記録の復旧が終わっていません"
    }

    static func message(_ status: Status, kind: StoreImport.ApplyResult) -> String {
        switch status {
        case .blocked where kind == .holdIncomplete:
            return "記録の入れ替えを始められず、読み込む記録を保留にもできませんでした。今の記録には何も触れていません。このまま記録を開くと、次に開き直したときに準備した記録へ自動で入れ替わり、その間に付けた記録が見えなくなるため、いまは記録を開いていません。「もう一度試す」で、読み込みを保留にします。保留にせずにアプリを開き直した場合は、準備した読み込みをもう一度試みます（その間は記録を開いていないので、付けた記録が隠れることはありません）。"
        case .blocked:
            return "前回の記録の入れ替えを、元に戻しきれませんでした。記録を守るため、いまは記録を開いていません。今の記録も読み込む記録も消していません。「もう一度試す」を押すか、アプリを開き直すと、続きから元に戻します。"
        case .stillBlocked:
            return "まだできませんでした。今の記録も読み込む記録も消していません。少し待ってから、もう一度お試しください。"
        case .recovered:
            return "アプリを完全に終了してから開き直してください（アプリの切り替え画面で上へスワイプして終了します）。読み込めなかった記録は、設定の「記録の読み込み」で、もう一度読み込むか取りやめるかを選べます。"
        }
    }
}
