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

/// 数値欄1つ分の編集（セット表の SetNumericField と、ルーティンの目標セット欄で共通）。
/// 編集を始めたときの値を覚えておき、欄を空にしたらその値へ戻す。読めた値はその場で反映し、明示の 0 は 0 として反映する。
/// 120 → 12 → 1 → 空欄 と一文字ずつ消した途中の値は、空にした時点で元の値へ戻るので、
/// 欄外タップ・完了・保存のどれを先に押しても残らない。読めない入力は反映しない（欄を離れたら今の値の表示に戻す）。
///
/// 欄に数字が入っていても、タップして最初に打った文字は元の数字を置き換える（2026-12-16 本人要望）。
/// 「55」の欄で「60」と打てば「5560」ではなく「60」。何も打たずに離れれば元の数字のまま。
/// 最初の操作が削除なら欄は空になり、そのまま離れれば元の数字に戻る（上の「空欄は元の値」と同じ）。
struct NumericFieldEdit<Value: Equatable> {
    private var original: Value?
    /// 編集を始めたときに欄に出ていた文字。
    private var originalText: String?
    private(set) var isEditing = false
    /// 編集を始めてから、まだ何も打っていない（次の入力で元の数字を置き換える）。
    private(set) var replacesOnInput = false

    /// 編集を始める（欄にフォーカスが入ったとき）。編集中に呼んでも、最初に覚えた値は変えない。
    /// text はそのとき欄に出ている文字（0 のときは空）。
    mutating func begin(_ current: Value, text: String? = nil) {
        guard !isEditing else { return }
        original = current
        originalText = text
        replacesOnInput = text != nil
        isEditing = true
    }

    /// 編集を終える（欄を離れたとき）。
    mutating func end() {
        original = nil
        originalText = nil
        replacesOnInput = false
        isEditing = false
    }

    /// 打った結果の文字を、欄に出す文字に直す。編集を始めて最初の入力なら、元の数字を除いて打った文字だけにする。
    mutating func replacingOriginal(_ text: String) -> String {
        guard replacesOnInput, let old = originalText, text != old else { return text }
        replacesOnInput = false
        return Self.typed(from: old, to: text)
    }

    /// old から new へ変わったときに、新しく入った文字（前後の同じ部分を除いた残り）。削除だけなら空。
    static func typed(from old: String, to new: String) -> String {
        let before = Array(old), after = Array(new)
        var head = 0
        while head < before.count, head < after.count, before[head] == after[head] { head += 1 }
        var tail = 0
        while tail < before.count - head, tail < after.count - head,
              before[before.count - 1 - tail] == after[after.count - 1 - tail] { tail += 1 }
        return String(after[head..<(after.count - tail)])
    }

    /// 文字が変わったときに反映する値。nil なら値は変えない。
    /// フォーカスの通知より先に文字が届いても、その時点の値を元の値として覚える。
    mutating func value(for text: String, current: Value, parse: (String) -> Value?) -> Value? {
        begin(current)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return original }
        return parse(text)
    }
}

/// 入力中は文字列をそのまま保持し、0.5 などを途中で整形しない。
/// 欄を空にしたら編集開始時の値へ戻す（NumericFieldEdit）。
struct SetNumericField<Format: ParseableFormatStyle>: View
where Format.FormatInput: AdditiveArithmetic, Format.FormatOutput == String {
    @Binding var value: Format.FormatInput
    let format: Format
    let keyboard: UIKeyboardType
    @State private var draft = ""
    @State private var edit = NumericFieldEdit<Format.FormatInput>()
    @FocusState private var focused: Bool

    private var display: String { SetInputText.value(value, formatted: format.format(value)) }

    private var input: Binding<String> {
        Binding(get: { draft }, set: { typed in
            let text = edit.replacingOriginal(typed)
            draft = text
            if let next = edit.value(for: text, current: value, parse: { SetInputText.parse($0, using: format) }),
               next != value {
                value = next
            }
        })
    }

    var body: some View {
        TextField("0", text: input)
            .keyboardType(keyboard)
            .focused($focused)
            .onAppear { draft = display }
            .onChange(of: focused) { _, isFocused in
                if isFocused {
                    edit.begin(value, text: display)
                } else {
                    edit.end()
                    draft = display
                }
            }
            .onChange(of: value) { _, _ in
                if !focused { draft = display }
            }
    }
}
