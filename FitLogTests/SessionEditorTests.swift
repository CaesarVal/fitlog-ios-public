import XCTest
@testable import FitLog

/// S08/S09 の表示と入力の規則をテストする（SPEC.md §3 S08・S09、§8）。
final class SessionEditorTests: XCTestCase {

    /// 休憩タイマーの表示「01:00」「02:00」。
    func testMinutesSeconds() {
        XCTAssertEqual(TimeFormat.minutesSeconds(60), "01:00")
        XCTAssertEqual(TimeFormat.minutesSeconds(120), "02:00")
        XCTAssertEqual(TimeFormat.minutesSeconds(2), "00:02")
        XCTAssertEqual(TimeFormat.minutesSeconds(-5), "00:00")
    }

    /// 有酸素の時間「00:15:00」。
    func testHoursMinutesSeconds() {
        XCTAssertEqual(TimeFormat.hoursMinutesSeconds(900), "00:15:00")
        XCTAssertEqual(TimeFormat.hoursMinutesSeconds(600), "00:10:00")
        XCTAssertEqual(TimeFormat.hoursMinutesSeconds(3_725), "01:02:05")
    }

    func testZeroIsOnlyAPlaceholder() {
        XCTAssertEqual(SetInputText.value(0, formatted: "0"), "")
        XCTAssertEqual(SetInputText.value(0.0, formatted: "0"), "")
        XCTAssertEqual(SetInputText.value(12, formatted: "12"), "12")
        XCTAssertEqual(SetInputText.value(0.5, formatted: "0.5"), "0.5")
        XCTAssertEqual(SetInputText.withZeroPlaceholder("0"), "")
        XCTAssertEqual(SetInputText.withZeroPlaceholder("12"), "12")
    }

    func testNumericDraftUsesLocaleAndDoesNotCommitEmptyOrInvalidText() {
        let locale = Locale(identifier: "ja_JP")
        let integers = IntegerFormatStyle<Int>.number.locale(locale)
        let decimals = FloatingPointFormatStyle<Double>.number.locale(locale)
        XCTAssertEqual(SetInputText.parse("12", using: integers), 12)
        XCTAssertEqual(SetInputText.parse("0", using: integers), 0)
        XCTAssertEqual(SetInputText.parse("0.5", using: decimals), 0.5)
        XCTAssertNil(SetInputText.parse("", using: integers))
        XCTAssertNil(SetInputText.parse("  ", using: decimals))
        XCTAssertNil(SetInputText.parse("abc", using: decimals))
    }

    /// セット表の列は記録タイプで変わる。
    func testSetColumns() {
        XCTAssertEqual(SetColumns.titles(for: .weightReps), ["セット", "kg", "回", "完了"])
        XCTAssertEqual(SetColumns.titles(for: .timeKcal), ["セット", "時間", "kcal", "完了"])
        XCTAssertEqual(SetColumns.titles(for: .timeOnly), ["セット", "時間", "完了"])
        XCTAssertEqual(SetColumns.titles(for: .repsOnly), ["セット", "回", "完了"])
    }

    /// 終了したら編集画面を記録詳細に置き換える。
    func testNavigatorShowDetailReplacesEditor() {
        let navigator = AppNavigator()
        let id = UUID()
        navigator.push(.workout(sessionId: id))
        navigator.showDetail(sessionId: id)
        XCTAssertEqual(navigator.path, [.sessionDetail(sessionId: id)])
    }
}
