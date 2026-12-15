import XCTest
@testable import FitLog

/// 数値欄（セット表の SetNumericField、ルーティンの目標セット欄）で、一文字ずつ消した途中の値が残らないことをテストする。
/// 欄を空にしたら編集開始時の値へ戻し、明示の 0 は 0 として反映する。
final class NumericFieldEditTests: XCTestCase {

    /// 画面の欄と同じ順で、編集開始 → 文字の変化 → 欄を離れる、を再現する。
    private struct Field<Value: Equatable> {
        var value: Value
        var edit = NumericFieldEdit<Value>()
        let parse: (String) -> Value?

        mutating func focus() { edit.begin(value) }

        mutating func type(_ text: String) {
            if let next = edit.value(for: text, current: value, parse: parse), next != value {
                value = next
            }
        }

        mutating func leave() { edit.end() }
    }

    private let integers = IntegerFormatStyle<Int>.number.locale(Locale(identifier: "ja_JP"))
    private let decimals = FloatingPointFormatStyle<Double>.number.locale(Locale(identifier: "ja_JP"))

    /// セット表の回数：120 → 12 → 1 → 空欄で欄外タップすると、120 に戻る（途中の 1 は残らない）。
    func testSetFieldBackspacingToEmptyRestoresOriginal() {
        var field = Field(value: 120, parse: { SetInputText.parse($0, using: self.integers) })
        field.focus()
        field.type("12")
        XCTAssertEqual(field.value, 12)
        field.type("1")
        XCTAssertEqual(field.value, 1)
        field.type("")
        XCTAssertEqual(field.value, 120)
        field.leave()
        XCTAssertEqual(field.value, 120)
    }

    /// 欄外タップの前に「完了」や保存へ進んでも、空欄の時点で値は元に戻っている（途中値は保存されない）。
    func testEmptyFieldHoldsOriginalBeforeLeaving() {
        var field = Field(value: 60.5, parse: { SetInputText.parse($0, using: self.decimals) })
        field.focus()
        for text in ["60.", "60", "6", ""] { field.type(text) }
        // ここで完了・保存されても、保存される値は元の値
        XCTAssertEqual(field.value, 60.5)
    }

    /// 明示の 0 は 0 として反映する（空欄とは区別する）。
    func testExplicitZeroIsKept() {
        var field = Field(value: 120, parse: { SetInputText.parse($0, using: self.integers) })
        field.focus()
        field.type("12")
        field.type("1")
        field.type("")
        field.type("0")
        XCTAssertEqual(field.value, 0)
        field.leave()
        XCTAssertEqual(field.value, 0)
    }

    /// 戻す先は「その回の」編集開始時の値。次の編集では、前回確定した値が元の値になる。
    func testOriginalIsCapturedPerEdit() {
        var field = Field(value: 10, parse: { SetInputText.parse($0, using: self.integers) })
        field.focus()
        field.type("8")
        field.leave()
        XCTAssertEqual(field.value, 8)

        field.focus()
        field.type("")
        XCTAssertEqual(field.value, 8)
        field.leave()
    }

    /// フォーカスの通知より先に文字が届いても、その時点の値を元の値として扱う。
    func testTypingBeforeFocusNoticeStillRestoresOriginal() {
        var field = Field(value: 120, parse: { SetInputText.parse($0, using: self.integers) })
        field.type("12")
        field.focus()   // 遅れて届いたフォーカス通知は、覚えた元の値を上書きしない
        field.type("1")
        field.type("")
        XCTAssertEqual(field.value, 120)
    }

    /// 読めない入力は反映しない。
    func testUnreadableInputDoesNotChangeValue() {
        var field = Field(value: 120, parse: { SetInputText.parse($0, using: self.integers) })
        field.focus()
        field.type("abc")
        XCTAssertEqual(field.value, 120)
    }

    /// ルーティンの目標回数：120 → 12 → 1 → 空欄で、120 に戻る。
    func testRoutineTargetBackspacingToEmptyRestoresOriginal() {
        var field = Field<Int?>(value: 120, parse: { RoutineTargetInput.reps($0).map { .some($0) } })
        field.focus()
        for text in ["12", "1", ""] { field.type(text) }
        XCTAssertEqual(field.value, 120)
        field.leave()
        XCTAssertEqual(field.value, 120)
    }

    /// ルーティンの目標重量が未設定なら、空欄に戻したとき未設定のまま（0 にしない）。明示の 0 は 0。
    func testRoutineTargetUnsetStaysUnsetButExplicitZeroIsZero() {
        var field = Field<Double?>(value: nil, parse: { RoutineTargetInput.weight($0).map { .some($0) } })
        field.focus()
        field.type("5")
        XCTAssertEqual(field.value, 5)
        field.type("")
        XCTAssertNil(field.value)
        field.type("0")
        XCTAssertEqual(field.value, .some(0))
        field.leave()
        XCTAssertEqual(field.value, .some(0))
    }

    /// ルーティンの目標 kcal も同じ（途中の値を残さない）。
    func testRoutineTargetKcalRestoresOriginal() {
        var field = Field<Double?>(value: 250, parse: { RoutineTargetInput.kcal($0).map { .some($0) } })
        field.focus()
        for text in ["25", "2", ""] { field.type(text) }
        XCTAssertEqual(field.value, .some(250))
    }
}
