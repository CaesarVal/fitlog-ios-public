import SwiftUI
import UIKit

/// シックな配色（SPEC.md §4）。参考アプリのライムグリーンは使わない。
/// アプリ内は端末の外観（ライト／ダーク）にかかわらずライト外観に統一する（Info.plist の UIUserInterfaceStyle と
/// ContentView の preferredColorScheme）。色はすべて固定色で、OS の外観に合わせて変わる色と混ぜない。
enum Theme {
    static let background = Color(hex: 0xF5F3EF)  // ウォームオフホワイト
    static let card = Color.white
    static let primary = Color(hex: 0x2F3E3A)    // 深いチャコールグリーン
    static let accent = Color(hex: 0x7A8B7E)     // 落ち着いたセージ
    /// セージを文字に使うときの濃い色（同じ色味。白・オフホワイトの上で 4.5:1 以上）。
    static let accentText = Color(hex: 0x5A675D)
    static let text = Color(hex: 0x26292B)       // 濃いチャコール
    /// 補助の文字。オフホワイト地・白カードの上でも読めるよう濃いめのグレー（段階10で #8A8F93 から変更）。
    static let subtext = Color(hex: 0x5F6468)    // グレー
    /// 部位タグなどの淡い背景（部位色をこの不透明度で重ねる）。
    static let tagBackgroundOpacity = 0.15

    // 休息リングの状態色（SPEC.md §3 S21。彩度を落とした色味）
    static let restIdle = Color(hex: 0xB9BDC0)     // グレー（記録なし・今日）
    static let restResting = Color(hex: 0x4F7CAC)  // 青（あと○日）
    static let restReached = Color(hex: 0x5E8F6A)  // 緑（目標達成）
    static let restOver = Color(hex: 0xD08A4E)     // オレンジ（超過○日）
}

extension RestState {
    /// リングと文字の色。
    var color: Color {
        switch self {
        case .noRecord, .today: return Theme.restIdle
        case .resting: return Theme.restResting
        case .reached: return Theme.restReached
        case .over: return Theme.restOver
        }
    }

    /// リングの下の文字の色。リングと同じ色味で、白カードの上で読める濃さにする。
    var textColor: Color {
        switch self {
        case .noRecord, .today: return Theme.subtext
        case .resting: return Color(hex: 0x3B6290)
        case .reached: return Color(hex: 0x44704F)
        case .over: return Color(hex: 0x9A5A26)
        }
    }
}

/// UIKit の標準部品（下部タブ・ナビゲーションバー）の見た目をライト外観の配色にそろえる。
enum AppAppearance {
    /// 下部タブの非選択の色（白地で読める濃さ）。
    static let tabUnselected = UIColor(Theme.subtext)
    /// 下部タブの選択の色（深緑）。
    static let tabSelected = UIColor(Theme.primary)

    @MainActor
    static func apply() {
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(Theme.card)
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
        nav.backgroundColor = UIColor(Theme.background)
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor(Theme.text)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(Theme.text)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = UIColor(Theme.primary)
    }
}

/// 文字と背景のコントラスト比（WCAG 2.x の相対輝度）。配色の回帰確認に使う。
enum ColorContrast {
    /// 色 fg を不透明度 opacity で背景 bg に重ねたあとの色（画面に実際に出る背景）。
    static func composite(_ fg: Color, opacity: Double, over bg: Color) -> Color {
        let f = components(fg), b = components(bg)
        func mix(_ x: Double, _ y: Double) -> Double { x * opacity + y * (1 - opacity) }
        return Color(.sRGB, red: mix(f.r, b.r), green: mix(f.g, b.g), blue: mix(f.b, b.b), opacity: 1)
    }

    static func components(_ color: Color) -> (r: Double, g: Double, b: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    static func ratio(_ a: Color, _ b: Color) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func luminance(_ color: Color) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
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

/// 部位カラー（SPEC.md §4。機能色として残し、彩度を落とした色味に統一）。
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

    /// 部位色を文字に使うときの濃い色（同じ色味）。白・オフホワイトの上でも、部位色を淡く重ねた背景の上でも 4.5:1 以上。
    var textColor: Color {
        switch self {
        case .chest: return Color(hex: 0x9B4945)
        case .back: return Color(hex: 0x466B4F)
        case .shoulder: return Color(hex: 0x895B33)
        case .biceps: return Color(hex: 0x7B6318)
        case .triceps: return Color(hex: 0x596C38)
        case .legs: return Color(hex: 0x3C6A6A)
        case .abs: return Color(hex: 0x695D80)
        case .cardio: return Color(hex: 0x476C76)
        case .weightlifting, .other: return Theme.subtext
        }
    }

    /// 部位色で塗りつぶした丸の上の文字（白では薄くなるため黒にする）。
    static let solidTagText = Color.black
}
