import SwiftUI
import UIKit

private struct KeyboardScopeKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

private extension EnvironmentValues {
    var keyboardTapScope: Namespace.ID? {
        get { self[KeyboardScopeKey.self] }
        set { self[KeyboardScopeKey.self] = newValue }
    }
}

private struct KeyboardInputBounds: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

private struct KeyboardInputRegion: ViewModifier {
    @Environment(\.keyboardTapScope) private var scope

    func body(content: Content) -> some View {
        content.background {
            if let scope {
                GeometryReader { proxy in
                    Color.clear.preference(key: KeyboardInputBounds.self,
                                           value: [proxy.frame(in: .named(scope))])
                }
                .allowsHitTesting(false)
            }
        }
    }
}

private struct OutsideKeyboardTap: ViewModifier {
    @Namespace private var scope
    @State private var fields: [CGRect] = []

    func body(content: Content) -> some View {
        content
            .environment(\.keyboardTapScope, scope)
            .coordinateSpace(name: scope)
            .contentShape(Rectangle())
            .onPreferenceChange(KeyboardInputBounds.self) { fields = $0 }
            // 子のボタンやスクロールを奪わず、別の入力欄へのフォーカス移動も妨げない。
            .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(scope)).onEnded { tap in
                guard !fields.contains(where: { $0.contains(tap.location) }) else { return }
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            })
    }
}

extension View {
    func dismissKeyboardOnOutsideTap() -> some View { modifier(OutsideKeyboardTap()) }
    func keepsKeyboardOnTap() -> some View { modifier(KeyboardInputRegion()) }
}
