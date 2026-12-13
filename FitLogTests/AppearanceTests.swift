import XCTest
import SwiftUI
import UIKit
@testable import FitLog

/// 配色（SPEC.md §4、段階10）。端末のライト／ダークに連動し、どちらの外観でも文字が実際の背景の上で読めることを確かめる。
/// 実機の画面の見た目そのものはここでは確かめない（外観の設定・色の値・コントラスト比まで）。
@MainActor
final class AppearanceTests: XCTestCase {

    private let light = UITraitCollection(userInterfaceStyle: .light)
    private let dark = UITraitCollection(userInterfaceStyle: .dark)
    private var both: [UITraitCollection] { [light, dark] }

    // MARK: - 外観の連動

    /// ライト固定を解除し、端末の外観に連動する（Info.plist に UIUserInterfaceStyle を置かない）。
    func testAppFollowsSystemAppearance() {
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle"))
    }

    /// ライトでは仕様 §4 の配色をそのまま使う（これまでの見た目を変えない）。
    func testLightColorsAreUnchanged() {
        XCTAssertEqual(hex(Theme.background, light), 0xF5F3EF)
        XCTAssertEqual(hex(Theme.card, light), 0xFFFFFF)
        XCTAssertEqual(hex(Theme.primary, light), 0x2F3E3A)
        XCTAssertEqual(hex(Theme.onPrimary, light), 0xFFFFFF)
        XCTAssertEqual(hex(Theme.text, light), 0x26292B)
        XCTAssertEqual(hex(Theme.subtext, light), 0x5F6468)
        XCTAssertEqual(hex(Theme.accent, light), 0x7A8B7E)
        XCTAssertEqual(hex(Theme.accentText, light), 0x5A675D)
    }

    /// ダークは真っ黒を避けた深緑がかったチャコール地、少し明るいカード、抑えたオフホワイトの文字。
    func testDarkPalette() {
        let bg = ColorContrast.components(Theme.background, traits: dark)
        let card = ColorContrast.components(Theme.card, traits: dark)
        let text = ColorContrast.components(Theme.text, traits: dark)
        // 真っ黒ではない
        XCTAssertGreaterThan(bg.r + bg.g + bg.b, 0.15)
        // 緑がかっている（緑が赤より強い）
        XCTAssertGreaterThan(bg.g, bg.r)
        XCTAssertGreaterThan(card.g, card.r)
        // カードは地より少し明るい
        XCTAssertGreaterThan(ColorContrast.luminance(Theme.card, traits: dark), ColorContrast.luminance(Theme.background, traits: dark))
        XCTAssertLessThan(ColorContrast.ratio(Theme.card, Theme.background, traits: dark), 1.5)
        // 文字は純白ではない（まぶしさを抑える）が十分明るい
        XCTAssertLessThan(text.r + text.g + text.b, 2.95)
        XCTAssertGreaterThan(ColorContrast.luminance(Theme.text, traits: dark), 0.7)
    }

    /// 外観に連動する色は、ライトとダークで実際に別の色になる（表示中に切り替えても描き直される動的な色）。
    func testThemeColorsSwitchWithAppearance() {
        for color in [Theme.background, Theme.card, Theme.primary, Theme.onPrimary, Theme.text, Theme.subtext, Theme.accentText] {
            XCTAssertNotEqual(hex(color, light), hex(color, dark))
        }
    }

    // MARK: - 文字のコントラスト（両方の外観、実際の背景）

    /// 地・カードと、OS 標準のリストの地・行・シートの上で、文字が 4.5:1 以上。
    func testTextContrastOnAllBackgrounds() {
        for traits in both {
            for bg in backgrounds() {
                for (name, fg) in [("text", Theme.text), ("subtext", Theme.subtext), ("primary", Theme.primary), ("accentText", Theme.accentText)] {
                    XCTAssertGreaterThanOrEqual(ColorContrast.ratio(fg, bg, traits: traits), 4.5,
                                                "\(name) \(traits.userInterfaceStyle.rawValue)")
                }
            }
        }
    }

    /// 深緑のボタン・FAB・選択中のチップ、無効時のグレーのボタン、文字色で塗ったボタンの上の文字。
    func testFilledButtonText() {
        for traits in both {
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.onPrimary, Theme.primary, traits: traits), 4.5)
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.onPrimary, Theme.subtext, traits: traits), 4.5)
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.onPrimary, Theme.text, traits: traits), 4.5)
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.background, Theme.text, traits: traits), 4.5)
        }
    }

    /// FAB メニューを開いたときの暗い幕の上の文字（幕を地・カードに重ねたあとの色で判定）。
    func testScrimText() {
        for traits in both {
            for base in [Theme.background, Theme.card] {
                let scrim = ColorContrast.composite(.black, opacity: Theme.scrimOpacity, over: base, traits: traits)
                XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.onScrim, scrim, traits: traits), 4.5)
            }
        }
    }

    /// 休息リングの下の文字（全状態）がカードの上で読める。
    func testRestRingLabelContrast() {
        for traits in both {
            for state in RestState.allCasesForTest {
                XCTAssertGreaterThanOrEqual(ColorContrast.ratio(state.textColor, Theme.card, traits: traits), 4.5, "\(state)")
            }
        }
    }

    /// 部位タグの文字は、地・カード・標準のリストの行と、そこに部位色を淡く重ねた背景の上で読める。
    func testBodyPartTagTextOnTintedBackground() {
        let bases = [Theme.background, Theme.card, Color(uiColor: .secondarySystemGroupedBackground)]
        for traits in both {
            for part in BodyPart.allCases {
                for base in bases {
                    let tinted = ColorContrast.composite(part.color, opacity: Theme.tagBackgroundOpacity, over: base, traits: traits)
                    XCTAssertGreaterThanOrEqual(ColorContrast.ratio(part.textColor, base, traits: traits), 4.5, "\(part)")
                    XCTAssertGreaterThanOrEqual(ColorContrast.ratio(part.textColor, tinted, traits: traits), 4.5, "\(part) tinted")
                }
            }
        }
    }

    /// セージの文字は、セージを淡く重ねた背景の上でも読める。
    func testAccentTextOnTint() {
        for traits in both {
            for base in [Theme.background, Theme.card] {
                let tinted = ColorContrast.composite(Theme.accent, opacity: Theme.tagBackgroundOpacity, over: base, traits: traits)
                XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.accentText, tinted, traits: traits), 4.5)
            }
        }
    }

    /// 部位色で塗りつぶした丸の上の文字（塗りは外観によらず同じ色）。
    func testSolidBodyPartTagText() {
        for traits in both {
            for part in BodyPart.allCases {
                XCTAssertGreaterThanOrEqual(ColorContrast.ratio(BodyPart.solidTagText, part.color, traits: traits), 4.5, "\(part)")
            }
        }
    }

    /// ダークの地や標準の行に、ライト用の濃い文字を載せると読めない（このテストが差を見分けられることの確認）。
    func testDarkTextOnDarkBackgroundWouldFail() {
        let lightOnlyText = Color(hex: 0x26292B)
        XCTAssertLessThan(ColorContrast.ratio(lightOnlyText, Theme.background, traits: dark), 4.5)
        XCTAssertLessThan(ColorContrast.ratio(lightOnlyText, Color(uiColor: .secondarySystemGroupedBackground), traits: dark), 4.5)
    }

    /// 機能色（部位色・休息リングの線）は両方の外観で変えていない。
    func testFunctionalColorsAreKept() {
        let expected: [BodyPart: UInt32] = [.chest: 0xC25B56, .back: 0x5E8F6A, .shoulder: 0xD08A4E, .biceps: 0xC9A227,
                                            .triceps: 0x8FAE5A, .legs: 0x4E8A8A, .abs: 0x8A7BA8, .cardio: 0x6FA8B8]
        for traits in both {
            for (part, value) in expected { XCTAssertEqual(hex(part.color, traits), value, "\(part)") }
            XCTAssertEqual(hex(Theme.restResting, traits), 0x4F7CAC)
            XCTAssertEqual(hex(Theme.restReached, traits), 0x5E8F6A)
            XCTAssertEqual(hex(Theme.restOver, traits), 0xD08A4E)
        }
    }

    // MARK: - 標準部品（下部タブ・ナビゲーションバー）

    /// 下部タブはカード色の地に、非選択はグレー・選択は深緑。ナビゲーションバーは地の色に文字色。両方の外観で読める。
    func testTabAndNavigationBarFollowPalette() {
        AppAppearance.apply()
        let tab = UITabBar.appearance().standardAppearance
        let nav = UINavigationBar.appearance().standardAppearance
        for traits in both {
            XCTAssertEqual(uiHex(tab.backgroundColor, traits), hex(Theme.card, traits))
            XCTAssertEqual(uiHex(tab.stackedLayoutAppearance.normal.iconColor, traits), hex(Theme.subtext, traits))
            XCTAssertEqual(uiHex(tab.stackedLayoutAppearance.selected.iconColor, traits), hex(Theme.primary, traits))
            XCTAssertEqual(uiHex(tab.stackedLayoutAppearance.normal.titleTextAttributes[.foregroundColor] as? UIColor, traits),
                           hex(Theme.subtext, traits))
            XCTAssertEqual(uiHex(tab.stackedLayoutAppearance.selected.titleTextAttributes[.foregroundColor] as? UIColor, traits),
                           hex(Theme.primary, traits))
            XCTAssertEqual(uiHex(nav.backgroundColor, traits), hex(Theme.background, traits))
            XCTAssertEqual(uiHex(nav.titleTextAttributes[.foregroundColor] as? UIColor, traits), hex(Theme.text, traits))
            XCTAssertEqual(uiHex(nav.largeTitleTextAttributes[.foregroundColor] as? UIColor, traits), hex(Theme.text, traits))
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Color(uiColor: AppAppearance.tabUnselected), Theme.card, traits: traits), 4.5)
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Color(uiColor: AppAppearance.tabSelected), Theme.card, traits: traits), 4.5)
        }
    }

    // MARK: - 表示中の外観切替（標準のリスト・フォームの地）

    /// リストの地の付け方は外観によらず同じ構造（if の枝分かれで別の物にしない）。
    /// 枝分かれがあると型に _ConditionalContent が現れ、外観を切り替えたときにリストが作り直されて
    /// スクロール位置や入力中のフォーカスを失うおそれがある。
    func testListBackgroundKeepsStructureAcrossAppearances() {
        let bodyType = String(reflecting: ThemedListBackground.Body.self)
        // 実際の型（中身の構造）が見えていることの確認
        XCTAssertTrue(bodyType.contains("ModifiedContent"), bodyType)
        XCTAssertFalse(bodyType.contains("_ConditionalContent"), bodyType)
    }

    /// 切り替わるのは引数（地の見せ方と色）だけ。ライトは標準の地のまま、ダークは標準の地を隠してチャコール地。
    func testListBackgroundStylePerAppearance() {
        let lightStyle = ListBackgroundStyle(colorScheme: .light)
        XCTAssertEqual(lightStyle.scrollContentBackground, .automatic)
        XCTAssertEqual(lightStyle.background, .clear)

        let darkStyle = ListBackgroundStyle(colorScheme: .dark)
        XCTAssertEqual(darkStyle.scrollContentBackground, .hidden)
        XCTAssertEqual(hex(darkStyle.background, dark), 0x1B2220)

        // ライト → ダーク → ライトと切り替えても、同じ外観なら同じ指定に戻る
        XCTAssertNotEqual(lightStyle, darkStyle)
        XCTAssertEqual(ListBackgroundStyle(colorScheme: .light), lightStyle)
        XCTAssertEqual(ListBackgroundStyle(colorScheme: .dark), darkStyle)
    }

    // MARK: - 補助

    /// 文字が載りうる背景。独自の地・カードに加え、OS 標準のリストの地・行・シート（ダークでは黒や灰色）も含める。
    private func backgrounds() -> [Color] {
        [Theme.background, Theme.card,
         Color(uiColor: .systemBackground), Color(uiColor: .secondarySystemBackground),
         Color(uiColor: .systemGroupedBackground), Color(uiColor: .secondarySystemGroupedBackground),
         Color(uiColor: .tertiarySystemGroupedBackground)]
    }

    private func hex(_ color: Color, _ traits: UITraitCollection) -> UInt32 { uiHex(UIColor(color), traits) ?? 0 }

    private func uiHex(_ ui: UIColor?, _ traits: UITraitCollection) -> UInt32? {
        guard let ui else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
    }
}

private extension RestState {
    /// 休息リングの全状態（値は表示色の確認にだけ使う）。
    static var allCasesForTest: [RestState] { [.noRecord, .today, .resting(remaining: 1), .reached, .over(days: 1)] }
}
