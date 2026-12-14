import SwiftUI

/// 「設定」を押した結果。失敗したときはシートを閉じず、選んだ値を残して理由を表示する。
enum DurationApplyResult: Equatable {
    case applied
    case failed(title: String, message: String)

    static let saveFailed = DurationApplyResult.failed(title: "保存できませんでした",
                                                       message: "選んだ時間はそのままです。もう一度お試しください。")
    /// ホイールを開いている間に休憩が終わった（終わった休憩は再開しない）。
    static let restEnded = DurationApplyResult.failed(
        title: "休憩が終了しました",
        message: "選んだ時間はそのままです。終了した休憩は再開しません。×で閉じて、必要なら拡大表示の「開始」から始めてください。")
}

/// 時・分・秒はシートだけの下書き。「設定」が成功したとき以外は元の値を変えない。
struct DurationWheelSheet: View {
    let title: String
    let onApply: (Int) -> DurationApplyResult
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DurationWheelDraft
    @State private var failure: (title: String, message: String)?

    init(title: String, initialSeconds: Int, maximumSeconds: Int, onApply: @escaping (Int) -> DurationApplyResult) {
        self.title = title
        self.onApply = onApply
        _draft = State(initialValue: DurationWheelDraft(seconds: initialSeconds, maximumSeconds: maximumSeconds))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Theme.background, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("キャンセル")
            }

            GeometryReader { geometry in
                let width = geometry.size.width / 3
                HStack(spacing: 0) {
                    wheel("時間", range: draft.hoursRange,
                          selection: Binding(get: { draft.hours }, set: { draft.selectHours($0) }), width: width)
                    wheel("分", range: draft.minutesRange,
                          selection: Binding(get: { draft.minutes }, set: { draft.selectMinutes($0) }), width: width)
                    wheel("秒", range: draft.secondsRange,
                          selection: Binding(get: { draft.second }, set: { draft.selectSeconds($0) }), width: width)
                }
            }
            .frame(height: 180)

            Button {
                switch onApply(draft.seconds) {
                case .applied:
                    dismiss()
                case let .failed(title, message):
                    failure = (title, message)
                }
            } label: {
                Text("設定")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(Theme.onPrimary)
                    .background(Theme.primary, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Theme.text)
        .background(Theme.card)
        .presentationDetents([.height(350), .large])
        .presentationDragIndicator(.visible)
        .alert(failure?.title ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure?.message ?? "")
        }
    }

    private func wheel(_ unit: String, range: ClosedRange<Int>, selection: Binding<Int>, width: CGFloat) -> some View {
        Picker(unit, selection: selection) {
            ForEach(range, id: \.self) { value in
                Text("\(value)\(unit)")
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .tag(value)
            }
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        .accessibilityLabel(Text(unit))
        .frame(width: width)
        .clipped()
        .contentShape(Rectangle())
    }
}
