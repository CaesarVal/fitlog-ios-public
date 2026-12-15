import SwiftUI

/// さわり心地の共通部品（AGENTS.md「デザイン原則（さわり心地）」。2026-12-16）。
/// 配色は変えず、動き・反応・遷移だけに使う。動きはばね（spring）にして、
/// 途中で次の操作が来ても、そのときの速さを引き継いで向きを変えられるようにする（完了を待たせない）。
enum TouchFeel {
    /// 押した・離したときの縮み。
    static let press: Animation = .spring(response: 0.22, dampingFraction: 0.75)
    /// メニューなどを開く・閉じる動き。
    static let reveal: Animation = .spring(response: 0.34, dampingFraction: 0.8)
    /// 状態の切り替え（完了のグレーアウト、選んだ日の枠など）。
    static let toggle: Animation = .snappy(duration: 0.22)
}

/// 押した瞬間に少し縮んで薄くなり、指を離すとばねで戻る。処理の完了は待たない。
/// 見た目（色・形）はラベルのままで、押したときの反応だけを足す。
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(TouchFeel.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    /// 押した瞬間に反応するボタン（PressableButtonStyle）。
    static var pressable: PressableButtonStyle { PressableButtonStyle() }

    /// 縮み方を指定する（大きなカードは控えめに）。
    static func pressable(scale: CGFloat) -> PressableButtonStyle { PressableButtonStyle(scale: scale) }
}
