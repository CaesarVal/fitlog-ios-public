import Foundation
import SwiftUI
import UIKit

/// 0 はプレースホルダーで伝え、入力文字には含めない。
enum SetInputText {
    static func withZeroPlaceholder(_ display: String) -> String {
        display == "0" ? "" : display
    }

    static func value<Value: AdditiveArithmetic>(_ value: Value, formatted: @autoclosure () -> String) -> String {
        value == .zero ? "" : formatted()
    }

    static func parse<Format: ParseableFormatStyle>(_ text: String, using format: Format) -> Format.FormatInput?
    where Format.FormatOutput == String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let parsed = try? format.parseStrategy.parse(text) else { return nil }
        if let decimal = parsed as? Double, !decimal.isFinite { return nil }
        return parsed
    }
}

/// 数字欄で起きた1回の変更。UITextField が知らせる、実際に置き換わる範囲と置き換える文字そのもの
/// （変更前後の文字の違いから推測しない）。
struct NumericTextChange: Equatable {
    /// 変更前の欄の文字。
    var text: String
    /// 置き換わる範囲（UITextField の NSRange。UTF-16 の位置と長さ）。
    var range: NSRange
    /// 置き換える文字（打った文字・貼った文字。削除なら空）。
    var replacement: String
    /// 変更の直前に範囲を選んでいたか（全選択・一部選択）。カーソルだけなら false。
    var hadSelection: Bool

    /// 範囲を置き換えた結果（普通の入力の結果）。範囲が文字の外なら nil。
    var replaced: String? {
        guard let bounds = Range(range, in: text) else { return nil }
        return text.replacingCharacters(in: bounds, with: replacement)
    }
}

/// 数値欄1つ分の編集（セット表の SetNumericField と、ルーティンの目標セット欄で共通）。
/// 編集を始めたときの値を覚えておき、欄を空にしたらその値へ戻す。読めた値はその場で反映し、明示の 0 は 0 として反映する。
/// 120 → 12 → 1 → 空欄 と一文字ずつ消した途中の値は、空にした時点で元の値へ戻るので、
/// 欄外タップ・完了・保存のどれを先に押しても残らない。読めない入力は反映しない（欄を離れたら今の値の表示に戻す）。
///
/// 欄に数字が入っていても、タップしてカーソルのまま最初に入力すると元の数字を置き換える（2026-12-16 本人要望）。
/// 「55」の欄で「60」と打てば「5560」ではなく「60」。カーソル位置に貼っても、貼った数字だけになる。
/// 最初の操作がカーソル位置の削除なら欄は空になり、そのまま離れれば元の数字に戻る（上の「空欄は元の値」と同じ）。
/// 範囲を選んでから打った・貼った・消した場合は、選んだ範囲だけを置き換える（「55」を全選択して「550」を貼れば 550、
/// 「5」を貼れば 5）。どちらなのかは UITextField が知らせる選択範囲で決める（NumericTextChange）。
struct NumericFieldEdit<Value: Equatable> {
    private var original: Value?
    private(set) var isEditing = false
    /// 編集を始めてから、まだ何も入力していない（次のカーソル入力で元の数字を置き換える）。
    private(set) var replacesOnInput = false

    /// 編集を始める（欄にフォーカスが入ったとき）。編集中に呼んでも、最初に覚えた値は変えない。
    /// replacesOnFirstInput が true なら、最初のカーソル入力で元の数字を置き換える。
    mutating func begin(_ current: Value, replacesOnFirstInput: Bool = false) {
        guard !isEditing else { return }
        original = current
        replacesOnInput = replacesOnFirstInput
        isEditing = true
    }

    /// 編集を終える（欄を離れたとき）。
    mutating func end() {
        original = nil
        replacesOnInput = false
        isEditing = false
    }

    /// 実際の変更から、欄に出す文字。範囲が文字の外なら nil（変更しない）。
    /// - 編集を始めて最初の入力がカーソル位置（範囲を選んでいない）→ 置き換える文字だけ（削除なら空）。
    /// - それ以外（範囲を選んでいた、または2回目以降）→ 範囲を置き換えた結果。
    mutating func apply(_ change: NumericTextChange) -> String? {
        guard let replaced = change.replaced else { return nil }
        let firstCursorInput = replacesOnInput && !change.hadSelection
        replacesOnInput = false
        return firstCursorInput ? change.replacement : replaced
    }

    /// 欄の文字が変わったときに反映する値。nil なら値は変えない。空欄は編集開始時の値。
    /// フォーカスの通知より先に文字が届いても、その時点の値を元の値として覚える。
    mutating func value(for text: String, current: Value, parse: (String) -> Value?) -> Value? {
        begin(current)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return original }
        return parse(text)
    }
}

/// 数字の入力欄（セット表・ルーティンの目標セット欄で共通）。
/// 文字の変更は UITextField から実際の範囲と文字で受け取り（NumericTextFieldView）、NumericFieldEdit の決まりで反映する。
/// 欄を離れたら（欄外タップ・別の欄へ移る・キーボードを閉じる）表示を今の値に揃える。
struct NumericInputField<Value: Equatable>: View {
    @Binding var value: Value
    let keyboard: UIKeyboardType
    /// 欄に出す文字（0 は空にして、プレースホルダーの「0」で伝える）。
    let display: (Value) -> String
    let parse: (String) -> Value?
    @State private var text = ""
    @State private var edit = NumericFieldEdit<Value>()
    @State private var editing = false

    var body: some View {
        NumericTextFieldView(text: $text, keyboard: keyboard,
                             onBegin: {
                                 editing = true
                                 edit.begin(value, replacesOnFirstInput: true)
                             },
                             onEnd: {
                                 editing = false
                                 edit.end()
                                 text = display(value)
                             },
                             onChange: { change in
                                 guard let shown = edit.apply(change) else { return nil }
                                 if let next = edit.value(for: shown, current: value, parse: parse), next != value {
                                     value = next
                                 }
                                 return shown
                             })
            .onAppear { text = display(value) }
            .onChange(of: value) { _, newValue in
                if !editing { text = display(newValue) }
            }
    }
}

/// UITextField の数字欄。変更のたびに、選んでいた範囲・置き換わる範囲・置き換える文字を onChange へ渡し、
/// 返った文字を欄に出す（UITextField 自身には書き換えさせない）。
struct NumericTextFieldView: UIViewRepresentable {
    @Binding var text: String
    let keyboard: UIKeyboardType
    let onBegin: () -> Void
    let onEnd: () -> Void
    /// 欄に出す文字を返す。nil なら変更しない。
    let onChange: (NumericTextChange) -> String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.keyboardType = keyboard
        field.textAlignment = .center
        field.font = UIFontMetrics(forTextStyle: .body)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: 17, weight: .regular))
        field.adjustsFontForContentSizeCategory = true
        field.textColor = Palette.text
        field.tintColor = Palette.primary
        field.attributedPlaceholder = NSAttributedString(string: "0", attributes: [.foregroundColor: Palette.subtext])
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartInsertDeleteType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.text = text
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        if field.keyboardType != keyboard { field.keyboardType = keyboard }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        let natural = uiView.intrinsicContentSize
        return CGSize(width: proposal.width ?? natural.width, height: natural.height)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: NumericTextFieldView

        init(_ parent: NumericTextFieldView) { self.parent = parent }

        func textFieldDidBeginEditing(_ textField: UITextField) { parent.onBegin() }

        func textFieldDidEndEditing(_ textField: UITextField) { parent.onEnd() }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            let selected = textField.selectedTextRange.map { !$0.isEmpty } ?? false
            let change = NumericTextChange(text: textField.text ?? "", range: range,
                                           replacement: string, hadSelection: selected)
            guard let shown = parent.onChange(change) else { return false }
            textField.text = shown
            // カーソルは入力した文字の後ろへ（最初の入力で置き換えたときは末尾）
            let caret = shown == change.replaced ? range.location + (string as NSString).length : (shown as NSString).length
            if let position = textField.position(from: textField.beginningOfDocument,
                                                 offset: min(caret, (shown as NSString).length)) {
                textField.selectedTextRange = textField.textRange(from: position, to: position)
            }
            parent.text = shown
            return false
        }
    }
}

/// セット表の数字欄。欄を空にしたら編集開始時の値へ戻す（NumericFieldEdit）。
struct SetNumericField<Format: ParseableFormatStyle>: View
where Format.FormatInput: AdditiveArithmetic, Format.FormatOutput == String {
    @Binding var value: Format.FormatInput
    let format: Format
    let keyboard: UIKeyboardType

    var body: some View {
        NumericInputField(value: $value, keyboard: keyboard,
                          display: { SetInputText.value($0, formatted: format.format($0)) },
                          parse: { SetInputText.parse($0, using: format) })
    }
}
