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

    static func duration(_ seconds: Int) -> String {
        value(seconds, formatted: TimeFormat.hoursMinutesSeconds(seconds))
    }

    static func parse<Format: ParseableFormatStyle>(_ text: String, using format: Format) -> Format.FormatInput?
    where Format.FormatOutput == String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let parsed = try? format.parseStrategy.parse(text) else { return nil }
        if let decimal = parsed as? Double, !decimal.isFinite { return nil }
        return parsed
    }
}

/// 入力中は文字列をそのまま保持し、0.5 などを途中で整形しない。
struct SetNumericField<Format: ParseableFormatStyle>: View
where Format.FormatInput: AdditiveArithmetic, Format.FormatOutput == String {
    @Binding var value: Format.FormatInput
    let format: Format
    let keyboard: UIKeyboardType
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var display: String { SetInputText.value(value, formatted: format.format(value)) }

    private var input: Binding<String> {
        Binding(get: { draft }, set: { text in
            draft = text
            if let parsed = SetInputText.parse(text, using: format), parsed != value {
                value = parsed
            }
        })
    }

    var body: some View {
        TextField("0", text: input)
            .keyboardType(keyboard)
            .focused($focused)
            .onAppear { draft = display }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { draft = display }
            }
            .onChange(of: value) { _, _ in
                if !focused { draft = display }
            }
    }
}
