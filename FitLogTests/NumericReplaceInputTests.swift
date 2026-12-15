import XCTest
@testable import FitLog

/// 数字欄の「最初の入力で置き換える」で、選んだ範囲の置き換え（全選択して貼り付け・一部を選んで打つ）を壊さないことをテストする。
/// セット表（SetNumericField）とルーティンの目標セット欄（TargetTextField）は同じ NumericFieldEdit を使うので、両方の読み方で確かめる。
/// 空欄は編集開始時の値へ戻し、明示の 0 は 0 のまま。
final class NumericReplaceInputTests: XCTestCase {

    /// 画面の欄と同じ順で、編集開始 → 欄の文字の変化 → 欄を離れる、を再現する。
    private struct Field<Value: Equatable> {
        var value: Value
        var text: String
        var edit = NumericFieldEdit<Value>()
        let display: (Value) -> String
        let parse: (String) -> Value?

        init(_ value: Value, display: @escaping (Value) -> String, parse: @escaping (String) -> Value?) {
            self.value = value
            self.display = display
            self.parse = parse
            text = SetInputText.withZeroPlaceholder(display(value))
        }

        mutating func focus() { edit.begin(value, text: text) }

        /// 欄の文字が changed になった（打つ・貼る・消す・選んだ範囲を置き換える）。
        mutating func change(to changed: String) {
            text = edit.replacingOriginal(changed)
            if let next = edit.value(for: text, current: value, parse: parse), next != value {
                value = next
            }
        }

        mutating func leave() {
            edit.end()
            text = SetInputText.withZeroPlaceholder(display(value))
        }
    }

    private static let integers = IntegerFormatStyle<Int>.number.locale(Locale(identifier: "ja_JP"))
    private static let decimals = FloatingPointFormatStyle<Double>.number.locale(Locale(identifier: "ja_JP"))

    /// セット表の回数（Int）。
    private func setReps(_ value: Int) -> Field<Int> {
        Field(value, display: { Self.integers.format($0) }, parse: { SetInputText.parse($0, using: Self.integers) })
    }

    /// セット表の重量（Double）。
    private func setWeight(_ value: Double) -> Field<Double> {
        Field(value, display: { Self.decimals.format($0) }, parse: { SetInputText.parse($0, using: Self.decimals) })
    }

    /// ルーティンの目標回数（未設定あり）。
    private func routineReps(_ value: Int?) -> Field<Int?> {
        Field(value, display: { String($0 ?? 0) }, parse: { RoutineTargetInput.reps($0).map { .some($0) } })
    }

    /// ルーティンの目標重量（未設定あり）。
    private func routineWeight(_ value: Double?) -> Field<Double?> {
        Field(value, display: { RoutineTargetInput.text($0 ?? 0) }, parse: { RoutineTargetInput.weight($0).map { .some($0) } })
    }

    // MARK: - 全選択して貼り付け

    /// 「55」を全選択して「50」を貼ると 50。共通の 5 を消して 0 にしない（セット表）。
    func testSelectAllPasteKeepsSharedDigitInSetField() {
        var field = setReps(55)
        field.focus()
        field.change(to: "50")
        XCTAssertEqual(field.text, "50")
        XCTAssertEqual(field.value, 50)
        field.leave()
        XCTAssertEqual(field.value, 50)

        var weight = setWeight(55)
        weight.focus()
        weight.change(to: "50")
        XCTAssertEqual(weight.value, 50)
        weight.change(to: "50.5")   // 2回目以降は普通に足される
        weight.leave()
        XCTAssertEqual(weight.value, 50.5)
    }

    /// ルーティンの目標欄も同じ（回数・重量）。
    func testSelectAllPasteKeepsSharedDigitInRoutineField() {
        var reps = routineReps(55)
        reps.focus()
        reps.change(to: "50")
        reps.leave()
        XCTAssertEqual(reps.value, .some(50))

        var weight = routineWeight(62.5)
        weight.focus()
        weight.change(to: "60.5")
        weight.leave()
        XCTAssertEqual(weight.value, .some(60.5))
    }

    /// 全選択して、前後が同じでない長い数字を貼っても、そのまま入る。
    func testSelectAllPasteLongerNumber() {
        var field = setReps(55)
        field.focus()
        field.change(to: "500")
        XCTAssertEqual(field.value, 500)
        XCTAssertEqual(NumericFieldEdit<Int>.typed(from: "55", to: "15"), "15")
        XCTAssertEqual(NumericFieldEdit<Int>.typed(from: "120", to: "100"), "100")
    }

    // MARK: - 一部を選んで置き換える

    /// 「120」の「2」を選んで「5」を打つと 150（選んだ範囲だけ置き換える）。
    func testPartialSelectionReplacesOnlySelection() {
        var field = setReps(120)
        field.focus()
        field.change(to: "150")
        XCTAssertEqual(field.text, "150")
        XCTAssertEqual(field.value, 150)
        field.leave()
        XCTAssertEqual(field.value, 150)

        var routine = routineReps(120)
        routine.focus()
        routine.change(to: "150")
        routine.leave()
        XCTAssertEqual(routine.value, .some(150))
    }

    // MARK: - 同じ数字

    /// 全選択して同じ数字を貼っても、値は変わらない。そのあと打てば最初の入力として置き換える。
    func testSelectAllPasteSameNumberKeepsValue() {
        var field = setReps(55)
        field.focus()
        field.change(to: "55")
        XCTAssertEqual(field.value, 55)
        field.change(to: "556")
        XCTAssertEqual(field.text, "6")
        XCTAssertEqual(field.value, 6)
    }

    /// 「55」の末尾・先頭・途中に同じ数字「5」を打っても、打った 5 だけになる（555 にならない）。
    func testTypingSameDigitReplaces() {
        var field = setReps(55)
        field.focus()
        field.change(to: "555")
        XCTAssertEqual(field.value, 5)
        XCTAssertEqual(NumericFieldEdit<Int>.typed(from: "55", to: "555"), "5")
        XCTAssertEqual(NumericFieldEdit<Int>.typed(from: "12", to: "112"), "1")
        XCTAssertEqual(NumericFieldEdit<Int>.typed(from: "12", to: "122"), "2")
    }

    // MARK: - 削除

    /// 最初に1文字消すと空になり、そのまま離れると元の数字（途中の値は保存しない）。
    func testFirstDeletionClearsThenLeavingRestores() {
        var field = setReps(55)
        field.focus()
        field.change(to: "5")
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(field.value, 55)
        field.leave()
        XCTAssertEqual(field.value, 55)

        var routine = routineWeight(62.5)
        routine.focus()
        routine.change(to: "62.")
        XCTAssertEqual(routine.value, .some(62.5))
        routine.leave()
        XCTAssertEqual(routine.value, .some(62.5))
    }

    /// 全選択して消すと空。離れると元の数字。明示の 0 を打てば 0。
    func testSelectAllDeleteRestoresAndExplicitZeroKept() {
        var field = setReps(55)
        field.focus()
        field.change(to: "")
        XCTAssertEqual(field.value, 55)
        field.leave()
        XCTAssertEqual(field.value, 55)

        field.focus()
        field.change(to: "")
        field.change(to: "0")
        XCTAssertEqual(field.value, 0)
        field.leave()
        XCTAssertEqual(field.value, 0)

        var routine = routineReps(nil)
        routine.focus()
        routine.change(to: "8")
        routine.change(to: "")
        routine.leave()
        XCTAssertNil(routine.value)   // 未設定は空欄にすれば未設定のまま
    }

    /// 「120」の一部を選んで消すのも最初の削除として扱い、空にする。離れれば元の数字。
    func testPartialSelectionDeleteFirstClears() {
        var field = setReps(120)
        field.focus()
        field.change(to: "10")
        XCTAssertEqual(field.text, "")
        field.leave()
        XCTAssertEqual(field.value, 120)
    }

    /// 2回目以降の削除は普通に1文字ずつ消える。空にすれば元の値へ戻る。
    func testLaterDeletionsAreNormal() {
        var field = setReps(55)
        field.focus()
        field.change(to: "556")   // → 6
        field.change(to: "61")
        field.change(to: "612")
        field.change(to: "61")
        XCTAssertEqual(field.value, 61)
        field.change(to: "6")
        field.change(to: "")
        XCTAssertEqual(field.value, 55)
    }
}
