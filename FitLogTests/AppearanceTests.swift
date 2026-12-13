import XCTest
import SwiftUI
import UIKit
@testable import FitLog

/// 段階10: 端末のライト／ダークにかかわらずアプリ内はライト外観に統一し、文字が読める配色であることを確かめる（SPEC.md §4）。
/// 実機の画面の見た目そのものはここでは確かめない（色の設定とコントラスト比まで）。
@MainActor
final class AppearanceTests: XCTestCase {

    private let light = UITraitCollection(userInterfaceStyle: .light)
    private let dark = UITraitCollection(userInterfaceStyle: .dark)

    /// アプリ全体（シート・メニュー・アラート・キーボードを含む）をライト外観に固定している。
    func testAppForcesLightAppearance() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String, "Light")
    }

    /// 仕様 §4 のオフホワイト・白・深緑は変えていない。
    func testSpecColorsAreKept() {
        XCTAssertEqual(hex(Theme.background), 0xF5F3EF)
        XCTAssertEqual(hex(Theme.card), 0xFFFFFF)
        XCTAssertEqual(hex(Theme.primary), 0x2F3E3A)
        XCTAssertEqual(hex(Theme.text), 0x26292B)
    }

    /// 配色は固定色で、端末がダークでも同じ色になる（OS の外観に合わせて変わる色と混ぜない）。
    func testThemeColorsDoNotFollowSystemAppearance() {
        let colors: [Color] = [Theme.background, Theme.card, Theme.primary, Theme.accent, Theme.text, Theme.subtext,
                               Theme.restIdle, Theme.restResting, Theme.restReached, Theme.restOver]
            + RestState.allCasesForTest.map(\.textColor)
        for color in colors {
            let ui = UIColor(color)
            XCTAssertEqual(ui.resolvedColor(with: light), ui.resolvedColor(with: dark))
        }
    }

    /// 文字は背景（オフホワイト）とカード（白）の上で読める濃さ（WCAG AA の 4.5:1 以上）。
    func testTextContrast() {
        for bg in [Theme.background, Theme.card] {
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.text, bg), 7)
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.subtext, bg), 4.5, "補助文字")
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Theme.primary, bg), 4.5, "深緑の文字・見出し")
        }
        // 深緑のボタン・FAB の上の白い文字
        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(.white, Theme.primary), 4.5)
    }

    /// 休息リングの下の文字（あと○日／目標達成／超過○日／記録なし／今日）が白カードの上で読める。
    func testRestRingLabelContrast() {
        for state in RestState.allCasesForTest {
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(state.textColor, Theme.card), 4.5, "\(state)")
        }
    }

    /// 下部タブは白地に、非選択はグレー・選択は深緑で、どちらも読める。
    func testTabBarAppearance() {
        AppAppearance.apply()
        let tab = UITabBar.appearance().standardAppearance
        XCTAssertEqual(uiHex(tab.backgroundColor), 0xFFFFFF)
        XCTAssertEqual(uiHex(tab.stackedLayoutAppearance.normal.iconColor), hex(Theme.subtext))
        XCTAssertEqual(uiHex(tab.stackedLayoutAppearance.selected.iconColor), hex(Theme.primary))
        XCTAssertEqual(uiHex(tab.stackedLayoutAppearance.normal.titleTextAttributes[.foregroundColor] as? UIColor), hex(Theme.subtext))
        XCTAssertEqual(uiHex(tab.stackedLayoutAppearance.selected.titleTextAttributes[.foregroundColor] as? UIColor), hex(Theme.primary))
        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Color(uiColor: AppAppearance.tabUnselected), Theme.card), 4.5)
        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(Color(uiColor: AppAppearance.tabSelected), Theme.card), 4.5)

        let nav = UINavigationBar.appearance().standardAppearance
        XCTAssertEqual(uiHex(nav.largeTitleTextAttributes[.foregroundColor] as? UIColor), hex(Theme.text))
        XCTAssertEqual(uiHex(nav.titleTextAttributes[.foregroundColor] as? UIColor), hex(Theme.text))
        XCTAssertEqual(uiHex(nav.backgroundColor), 0xF5F3EF)
    }

    // MARK: - 残っていた薄い文字（段階10のレビュー対応）

    /// 文字の色 fg が、白・オフホワイト、およびそれらに色 tint を淡く重ねた背景（実際に画面に出る背景）で 4.5:1 以上。
    private func assertReadable(_ fg: Color, tint: Color?, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        var backgrounds = [Theme.card, Theme.background]
        if let tint {
            backgrounds += [Theme.card, Theme.background].map {
                ColorContrast.composite(tint, opacity: Theme.tagBackgroundOpacity, over: $0)
            }
        }
        for bg in backgrounds {
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(fg, bg), 4.5, label, file: file, line: line)
        }
    }

    /// 部位タグ（メニュー・ルーティン・記録など）の文字は、部位色を淡く重ねた背景の上でも読める。
    func testBodyPartTagTextOnTintedBackground() {
        for part in BodyPart.allCases {
            assertReadable(part.textColor, tint: part.color, "\(part)")
        }
    }

    /// 以前の組み合わせ（部位色そのままの文字）は読みにくかった（このテストが本当に差を見ていることの確認）。
    func testOriginalBodyPartColorWasTooLightOnTint() {
        let tinted = ColorContrast.composite(BodyPart.biceps.color, opacity: Theme.tagBackgroundOpacity, over: Theme.card)
        XCTAssertLessThan(ColorContrast.ratio(BodyPart.biceps.color, tinted), 4.5)
        XCTAssertLessThan(ColorContrast.ratio(Theme.accent, Theme.card), 4.5)
    }

    /// 部位色で塗りつぶした丸（履歴の部位タグ）の上の文字。
    func testSolidBodyPartTagText() {
        for part in BodyPart.allCases {
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(BodyPart.solidTagText, part.color), 4.5, "\(part)")
        }
    }

    /// ホームの週の達成率・履歴の選択件数・休憩終了の表示（セージの文字）。
    func testAccentText() {
        assertReadable(Theme.accentText, tint: Theme.accent, "accentText")
    }

    /// 基調色・機能色（部位色・セージ）は変えていない。
    func testFunctionalColorsAreKept() {
        XCTAssertEqual(hex(Theme.accent), 0x7A8B7E)
        let expected: [BodyPart: UInt32] = [.chest: 0xC25B56, .back: 0x5E8F6A, .shoulder: 0xD08A4E, .biceps: 0xC9A227,
                                            .triceps: 0x8FAE5A, .legs: 0x4E8A8A, .abs: 0x8A7BA8, .cardio: 0x6FA8B8]
        for (part, value) in expected { XCTAssertEqual(hex(part.color), value, "\(part)") }
    }

    private func hex(_ color: Color) -> UInt32 { uiHex(UIColor(color)) ?? 0 }

    private func uiHex(_ ui: UIColor?) -> UInt32? {
        guard let ui else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.resolvedColor(with: light).getRed(&r, green: &g, blue: &b, alpha: &a)
        return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
    }
}

private extension RestState {
    /// 休息リングの全状態（値は表示色の確認にだけ使う）。
    static var allCasesForTest: [RestState] { [.noRecord, .today, .resting(remaining: 1), .reached, .over(days: 1)] }
}
