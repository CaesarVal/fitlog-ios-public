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

    /// 時間の入力: 分だけ、分:秒、時:分:秒。読めないものは nil。
    func testParseDuration() {
        XCTAssertEqual(TimeFormat.parseDuration("15"), 900)
        XCTAssertEqual(TimeFormat.parseDuration("15:30"), 930)
        XCTAssertEqual(TimeFormat.parseDuration("00:15:00"), 900)
        XCTAssertEqual(TimeFormat.parseDuration(" 1:15:00 "), 4_500)
        XCTAssertNil(TimeFormat.parseDuration(""))
        XCTAssertNil(TimeFormat.parseDuration("abc"))
        XCTAssertNil(TimeFormat.parseDuration("10:75"))
        XCTAssertNil(TimeFormat.parseDuration("1:2:3:4"))
        XCTAssertNil(TimeFormat.parseDuration("-5"))
        // 入力途中の形（10:75 を打つ途中の 10:7 など）は値にしない
        XCTAssertNil(TimeFormat.parseDuration("10:7"))
        XCTAssertNil(TimeFormat.parseDuration("1:5:00"))
        XCTAssertNil(TimeFormat.parseDuration("15:"))
        // 上限 99:59:59。大きな数の貼り付けでも落ちずに nil
        XCTAssertEqual(TimeFormat.parseDuration("99:59:59"), TimeFormat.maxSeconds)
        XCTAssertEqual(TimeFormat.parseDuration("5999:59"), TimeFormat.maxSeconds)
        XCTAssertNil(TimeFormat.parseDuration("100:00:00"))
        XCTAssertNil(TimeFormat.parseDuration("6000"))
        XCTAssertNil(TimeFormat.parseDuration("153722867280912930"))
        XCTAssertNil(TimeFormat.parseDuration("9223372036854775807:00"))
        XCTAssertNil(TimeFormat.parseDuration("99999999999999999999"))
    }

    /// 入力中（未確定）や読めなかった欄が残っていれば、開始・終了を止める。赤枠は読めなかった欄だけ。
    func testSetInputValidation() {
        let validation = SetInputValidation()
        let a = UUID(), b = UUID()
        XCTAssertFalse(validation.hasInvalid)
        validation.markPending(a)
        XCTAssertTrue(validation.hasInvalid)
        XCTAssertFalse(validation.isInvalid(a))
        validation.markInvalid(a)
        XCTAssertTrue(validation.isInvalid(a))
        validation.markPending(a)                   // 打ち直し始めたら赤枠は消える
        XCTAssertFalse(validation.isInvalid(a))
        validation.markInvalid(b)
        validation.clear(a)
        XCTAssertTrue(validation.hasInvalid)
        validation.clear(b)
        XCTAssertFalse(validation.hasInvalid)
    }

    /// 確定したときだけ読む。1→15→15:→15:30 と打っても、確定した 15:30 だけが値になる。
    /// 途中の「15:」で確定しようとしても読めず、値は元のまま（nil）。
    func testDurationCommit() {
        XCTAssertNil(DurationInput.commit("15:"))
        XCTAssertEqual(DurationInput.commit("15:30")?.seconds, 930)
        XCTAssertEqual(DurationInput.commit("15:30")?.text, "00:15:30")
        XCTAssertEqual(DurationInput.commit("15")?.seconds, 900)
    }

    func testZeroIsOnlyAPlaceholder() {
        XCTAssertEqual(SetInputText.value(0, formatted: "0"), "")
        XCTAssertEqual(SetInputText.value(0.0, formatted: "0"), "")
        XCTAssertEqual(SetInputText.value(12, formatted: "12"), "12")
        XCTAssertEqual(SetInputText.value(0.5, formatted: "0.5"), "0.5")
        XCTAssertEqual(SetInputText.withZeroPlaceholder("0"), "")
        XCTAssertEqual(SetInputText.withZeroPlaceholder("12"), "12")
        XCTAssertEqual(SetInputText.duration(0), "")
        XCTAssertEqual(SetInputText.duration(930), "00:15:30")
        XCTAssertEqual(DurationInput.commit("0")?.seconds, 0)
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
