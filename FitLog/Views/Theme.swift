import SwiftUI
import UIKit

/// シックな配色（SPEC.md §4）。参考アプリのライムグリーンは使わない。
/// 端末の外観（ライト／ダーク）に連動する。ライトは仕様 §4 の配色そのまま（オフホワイト地・白カード・深緑）。
/// ダークは真っ黒を避けた深緑がかったチャコール地・少し明るいカード・まぶしさを抑えたオフホワイトの文字。
/// 色はすべてこの2組（`Palette`）から作り、OS の標準色と独自色を混ぜて「暗い地に暗い文字」にならないようにする。
enum Theme {
    static let background = Color(uiColor: Palette.background)  // ライト: ウォームオフホワイト／ダーク: 深緑がかったチャコール
    static let card = Color(uiColor: Palette.card)              // ライト: 白／ダーク: 少し明るいチャコール
    static let primary = Color(uiColor: Palette.primary)        // ライト: 深いチャコールグリーン／ダーク: 明るめの深緑
    /// 深緑（primary）で塗った面の上の文字・アイコン（ライト: 白／ダーク: チャコール）。
    static let onPrimary = Color(uiColor: Palette.onPrimary)
    static let accent = Color(uiColor: Palette.accent)          // 落ち着いたセージ
    /// セージを文字に使うときの色（同じ色味。白・オフホワイト／ダークの地の上で 4.5:1 以上）。
    static let accentText = Color(uiColor: Palette.accentText)
    static let text = Color(uiColor: Palette.text)              // ライト: 濃いチャコール／ダーク: 抑えたオフホワイト
    /// 補助の文字（段階10で濃く／ダークでは明るめのグレー）。
    static let subtext = Color(uiColor: Palette.subtext)
    /// 暗い幕（FAB メニューを開いたとき）の上の文字。幕は外観によらず暗いので、抑えたオフホワイトに固定する。
    static let onScrim = Color(hex: 0xF2F0EB)
    /// 暗い幕の濃さ（明るい地の上でも幕の上の文字が 4.5:1 以上になる濃さ。段階10で 0.45 から濃くした）。
    static let scrimOpacity = 0.6
    /// 部位タグなどの淡い背景（部位色をこの不透明度で重ねる）。
    static let tagBackgroundOpacity = 0.15

    // 休息リングの状態色（SPEC.md §3 S21。彩度を落とした色味。リングの線は両方の外観で同じ色）
    static let restIdle = Color(hex: 0xB9BDC0)     // グレー（記録なし・今日）
    static let restResting = Color(hex: 0x4F7CAC)  // 青（あと○日）
    static let restReached = Color(hex: 0x5E8F6A)  // 緑（目標達成）
    static let restOver = Color(hex: 0xD08A4E)     // オレンジ（超過○日）
}

/// 外観ごとの色の組（SPEC.md §4）。UIKit の標準部品（タブ・ナビゲーションバー）にも同じ色を渡す。
enum Palette {
    static let background = dynamic(light: 0xF5F3EF, dark: 0x1B2220)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x252E2B)
    static let primary = dynamic(light: 0x2F3E3A, dark: 0x93BBAA)
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x1B2220)
    static let accent = dynamic(light: 0x7A8B7E, dark: 0x8FA394)
    static let accentText = dynamic(light: 0x5A675D, dark: 0xA8BDAE)
    static let text = dynamic(light: 0x26292B, dark: 0xE6E4DF)
    static let subtext = dynamic(light: 0x5F6468, dark: 0xA3ABA7)

    /// ライト／ダークで色を切り替える（表示中に外観を切り替えても、その場で描き直される）。
    static func dynamic(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }
    }
}

extension RestState {
    /// リングの色（両方の外観で同じ）。
    var color: Color {
        switch self {
        case .noRecord, .today: return Theme.restIdle
        case .resting: return Theme.restResting
        case .reached: return Theme.restReached
        case .over: return Theme.restOver
        }
    }

    /// リングの下の文字の色。リングと同じ色味で、カードの上で読める濃さ（ダークでは明るさ）にする。
    var textColor: Color {
        switch self {
        case .noRecord, .today: return Theme.subtext
        case .resting: return Color(uiColor: Palette.dynamic(light: 0x3B6290, dark: 0x94B8E0))
        case .reached: return Color(uiColor: Palette.dynamic(light: 0x44704F, dark: 0x93C9A1))
        case .over: return Color(uiColor: Palette.dynamic(light: 0x9A5A26, dark: 0xE2AD7E))
        }
    }
}

/// UIKit の標準部品（下部タブ・ナビゲーションバー）の見た目を配色にそろえる（外観に連動）。
enum AppAppearance {
    /// 下部タブの非選択の色。
    static let tabUnselected = Palette.subtext
    /// 下部タブの選択の色（深緑）。
    static let tabSelected = Palette.primary

    @MainActor
    static func apply() {
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = Palette.card
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.normal.iconColor = tabUnselected
            item.normal.titleTextAttributes = [.foregroundColor: tabUnselected]
            item.selected.iconColor = tabSelected
            item.selected.titleTextAttributes = [.foregroundColor: tabSelected]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = Palette.background
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: Palette.text]
        nav.largeTitleTextAttributes = [.foregroundColor: Palette.text]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = Palette.primary
    }
}

/// 標準のリスト・フォームの地の決め方。ダークでは OS 標準の黒い地を隠してチャコール地にし、
/// ライトは標準の地のまま（仕様の見た目を変えない）。
struct ListBackgroundStyle: Equatable {
    let scrollContentBackground: Visibility
    let background: Color

    init(colorScheme: ColorScheme) {
        if colorScheme == .dark {
            scrollContentBackground = .hidden
            background = Theme.background
        } else {
            scrollContentBackground = .automatic
            background = .clear
        }
    }
}

/// 標準のリスト・フォームの地を配色にそろえる。
/// 外観ごとに if で枝分かれさせると、表示中に外観を切り替えたときにリストが別の物として作り直され、
/// スクロール位置や入力中のフォーカスなどが失われるおそれがある。そのため content は1か所だけに置き、
/// 地の見せ方と色だけを引数で切り替える（構造は外観によらず同じ）。
struct ThemedListBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let style = ListBackgroundStyle(colorScheme: colorScheme)
        content
            .scrollContentBackground(style.scrollContentBackground)
            .background(style.background)
    }
}

extension View {
    /// 標準のリスト・フォームの地を配色にそろえる（ThemedListBackground）。
    func themedListBackground() -> some View {
        modifier(ThemedListBackground())
    }
}

/// 文字と背景のコントラスト比（WCAG 2.x の相対輝度）。配色の回帰確認に使う。
/// 外観で変わる色は、指定した外観（traits）で解決してから比べる。
enum ColorContrast {
    /// 色 fg を不透明度 opacity で背景 bg に重ねたあとの色（画面に実際に出る背景）。
    static func composite(_ fg: Color, opacity: Double, over bg: Color,
                          traits: UITraitCollection = UITraitCollection(userInterfaceStyle: .light)) -> Color {
        let f = components(fg, traits: traits), b = components(bg, traits: traits)
        func mix(_ x: Double, _ y: Double) -> Double { x * opacity + y * (1 - opacity) }
        return Color(.sRGB, red: mix(f.r, b.r), green: mix(f.g, b.g), blue: mix(f.b, b.b), opacity: 1)
    }

    static func components(_ color: Color,
                           traits: UITraitCollection = UITraitCollection(userInterfaceStyle: .light)) -> (r: Double, g: Double, b: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    static func ratio(_ a: Color, _ b: Color,
                      traits: UITraitCollection = UITraitCollection(userInterfaceStyle: .light)) -> Double {
        let la = luminance(a, traits: traits), lb = luminance(b, traits: traits)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func luminance(_ color: Color,
                          traits: UITraitCollection = UITraitCollection(userInterfaceStyle: .light)) -> Double {
        let c = components(color, traits: traits)
        func linear(_ v: Double) -> Double {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// 部位カラー（SPEC.md §4。機能色として残し、彩度を落とした色味に統一。リング・ドット・塗りは両方の外観で同じ色）。
extension BodyPart {
    var color: Color {
        switch self {
        case .chest: return Color(hex: 0xC25B56)       // 赤
        case .back: return Color(hex: 0x5E8F6A)        // 緑
        case .shoulder: return Color(hex: 0xD08A4E)    // 橙
        case .biceps: return Color(hex: 0xC9A227)      // 黄
        case .triceps: return Color(hex: 0x8FAE5A)     // 黄緑
        case .legs: return Color(hex: 0x4E8A8A)        // 青緑
        case .abs: return Color(hex: 0x8A7BA8)         // 紫
        case .cardio: return Color(hex: 0x6FA8B8)      // 水色
        case .weightlifting: return Color(hex: 0x8A8F93)
        case .other: return Color(hex: 0x8A8F93)
        }
    }

    /// 部位色を文字に使うときの色（同じ色味）。ライトは濃く、ダークは明るくして、地の上でも、
    /// 部位色を淡く重ねた背景の上でも 4.5:1 以上。
    var textColor: Color {
        switch self {
        case .chest: return Color(uiColor: Palette.dynamic(light: 0x9B4945, dark: 0xD79491))
        case .back: return Color(uiColor: Palette.dynamic(light: 0x466B4F, dark: 0x8BAE94))
        case .shoulder: return Color(uiColor: Palette.dynamic(light: 0x895B33, dark: 0xD79C69))
        case .biceps: return Color(uiColor: Palette.dynamic(light: 0x7B6318, dark: 0xCBA630))
        case .triceps: return Color(uiColor: Palette.dynamic(light: 0x596C38, dark: 0x97B466))
        case .legs: return Color(uiColor: Palette.dynamic(light: 0x3C6A6A, dark: 0x83ADAD))
        case .abs: return Color(uiColor: Palette.dynamic(light: 0x695D80, dark: 0xABA0C0))
        case .cardio: return Color(uiColor: Palette.dynamic(light: 0x476C76, dark: 0x7FB2C0))
        case .weightlifting, .other: return Color(uiColor: Palette.dynamic(light: 0x5F6468, dark: 0xA3A7AA))
        }
    }

    /// 部位色で塗りつぶした丸の上の文字（白では薄くなるため黒。塗りは外観によらず同じ色）。
    static let solidTagText = Color.black
}
