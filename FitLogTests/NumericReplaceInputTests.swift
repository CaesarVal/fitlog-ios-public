import XCTest
import SwiftData
@testable import FitLog

/// 数字欄の入力を、UITextField が知らせる実際の選択範囲と置き換える文字で反映することをテストする
/// （変更前後の文字の違いから推測しない）。セット表（SetNumericField）とルーティンの目標セット欄（TargetTextField）は
/// 同じ NumericInputField・NumericFieldEdit を使うので、両方の読み方で確かめる。
/// - カーソルのまま最初に入力したら、元の数字を置き換える（本人要望）
/// - 範囲を選んでの入力・貼り付け・削除は、選んだ範囲だけを置き換える
/// - 空欄は編集開始時の値に戻し、明示の 0 は 0、未設定の目標は未設定のまま
final class NumericReplaceInputTests: XCTestCase {

    /// 画面の欄と同じ順で、編集開始 → UITextField が知らせる変更 → 欄を離れる、を再現する。
    private struct Field<Value: Equatable> {
        var value: Value
        var text: String
        var edit = NumericFieldEdit<Value>()
        let display: (Value) -> String
        let parse: (String) -> Value?
        /// 値が変わるたびに呼ぶ（画面ではモデルへの書き込み）。
        var onValue: (Value) -> Void = { _ in }

        init(_ value: Value, display: @escaping (Value) -> String, parse: @escaping (String) -> Value?) {
            self.value = value
            self.display = display
            self.parse = parse
            text = display(value)
        }

        private var length: Int { (text as NSString).length }

        mutating func focus() { edit.begin(value, replacesOnFirstInput: true) }

        /// カーソル（範囲を選んでいない）の位置 at に、打つ・貼る。at を省けば末尾。
        mutating func atCaret(_ typed: String, at: Int? = nil) {
            apply(NSRange(location: at ?? length, length: 0), typed, selected: false)
        }

        /// カーソルの前の1文字を削除キーで消す。
        mutating func backspace() {
            apply(NSRange(location: max(0, length - 1), length: min(1, length)), "", selected: false)
        }

        /// 全選択して、打つ・貼る（空なら削除）。
        mutating func selectAll(_ typed: String) {
            apply(NSRange(location: 0, length: length), typed, selected: true)
        }

        /// 一部を選んで、打つ・貼る（空なら削除）。
        mutating func select(_ range: NSRange, _ typed: String) {
            apply(range, typed, selected: true)
        }

        private mutating func apply(_ range: NSRange, _ typed: String, selected: Bool) {
            guard let shown = edit.apply(NumericTextChange(text: text, range: range, replacement: typed,
                                                           hadSelection: selected)) else { return }
            text = shown
            if let next = edit.value(for: shown, current: value, parse: parse), next != value {
                value = next
                onValue(next)
            }
        }

        /// 欄を離れる（欄外タップ・別の欄へ移る・キーボードを閉じる）。
        mutating func leave() {
            edit.end()
            text = display(value)
        }
    }

    private static let integers = IntegerFormatStyle<Int>.number.locale(Locale(identifier: "ja_JP"))
    private static let decimals = FloatingPointFormatStyle<Double>.number.locale(Locale(identifier: "ja_JP"))

    /// セット表の回数（Int）。
    private func setReps(_ value: Int) -> Field<Int> {
        Field(value, display: { SetInputText.value($0, formatted: Self.integers.format($0)) },
              parse: { SetInputText.parse($0, using: Self.integers) })
    }

    /// セット表の重量（Double）。
    private func setWeight(_ value: Double) -> Field<Double> {
        Field(value, display: { SetInputText.value($0, formatted: Self.decimals.format($0)) },
              parse: { SetInputText.parse($0, using: Self.decimals) })
    }

    /// ルーティンの目標回数（未設定あり）。
    private func routineReps(_ value: Int?) -> Field<Int?> {
        Field(value, display: { SetInputText.withZeroPlaceholder(String($0 ?? 0)) },
              parse: { RoutineTargetInput.reps($0).map { .some($0) } })
    }

    /// ルーティンの目標重量（未設定あり）。
    private func routineWeight(_ value: Double?) -> Field<Double?> {
        Field(value, display: { SetInputText.withZeroPlaceholder(RoutineTargetInput.text($0 ?? 0)) },
              parse: { RoutineTargetInput.weight($0).map { .some($0) } })
    }

    // MARK: - 貼り付けと打鍵で、欄の文字が同じになる2つの場合

    /// 「55」→「550」：全選択して「550」を貼れば 550。カーソルのまま末尾に「0」を打てば、最初の入力なので 0。
    func testSelectAllPaste550DiffersFromTypingZeroAtEnd() {
        var pasted = setReps(55)
        pasted.focus()
        pasted.selectAll("550")
        XCTAssertEqual(pasted.text, "550")
        XCTAssertEqual(pasted.value, 550)
        pasted.leave()
        XCTAssertEqual(pasted.value, 550)

        var typed = setReps(55)
        typed.focus()
        typed.atCaret("0")
        XCTAssertEqual(typed.text, "0")
        XCTAssertEqual(typed.value, 0)   // 明示の 0
        typed.leave()
        XCTAssertEqual(typed.value, 0)

        var routine = routineReps(55)
        routine.focus()
        routine.selectAll("550")
        routine.leave()
        XCTAssertEqual(routine.value, .some(550))
    }

    /// 「55」→「5」：全選択して「5」を貼れば 5。カーソルのまま削除キーなら空欄で、離れれば元の 55。
    func testSelectAllPaste5DiffersFromBackspace() {
        var pasted = setReps(55)
        pasted.focus()
        pasted.selectAll("5")
        XCTAssertEqual(pasted.text, "5")
        XCTAssertEqual(pasted.value, 5)
        pasted.leave()
        XCTAssertEqual(pasted.value, 5)

        var deleted = setReps(55)
        deleted.focus()
        deleted.backspace()
        XCTAssertEqual(deleted.text, "")
        XCTAssertEqual(deleted.value, 55)
        deleted.leave()
        XCTAssertEqual(deleted.value, 55)

        var routine = routineWeight(55)
        routine.focus()
        routine.selectAll("5")
        routine.leave()
        XCTAssertEqual(routine.value, .some(5))
    }

    // MARK: - 全選択して貼り付け

    /// 「55」を全選択して「50」を貼ると 50（共通の 5 を消さない）。重量・目標欄も同じ。
    func testSelectAllPasteSharedDigit() {
        var reps = setReps(55)
        reps.focus()
        reps.selectAll("50")
        reps.leave()
        XCTAssertEqual(reps.value, 50)

        var weight = setWeight(62.5)
        weight.focus()
        weight.selectAll("60.5")
        weight.leave()
        XCTAssertEqual(weight.value, 60.5)

        var routine = routineWeight(62.5)
        routine.focus()
        routine.selectAll("62")
        routine.leave()
        XCTAssertEqual(routine.value, .some(62))
    }

    /// 全選択して同じ数字を貼っても値は変わらない。そのあとカーソルで打てば普通に足される（最初の入力は済んでいる）。
    func testSelectAllPasteSameNumber() {
        var field = setReps(55)
        field.focus()
        field.selectAll("55")
        XCTAssertEqual(field.value, 55)
        field.atCaret("6")
        XCTAssertEqual(field.text, "556")
        XCTAssertEqual(field.value, 556)
    }

    // MARK: - 一部を選んで置き換える

    /// 「120」の「2」を選んで「5」を打つと 150。最初の入力でも、選んだ範囲だけ置き換える。
    func testPartialSelectionReplacesOnlySelection() {
        var field = setReps(120)
        field.focus()
        field.select(NSRange(location: 1, length: 1), "5")
        XCTAssertEqual(field.text, "150")
        XCTAssertEqual(field.value, 150)

        var routine = routineReps(120)
        routine.focus()
        routine.select(NSRange(location: 1, length: 1), "5")
        routine.leave()
        XCTAssertEqual(routine.value, .some(150))
    }

    /// 一部を選んで消すと、その範囲だけ消える（「120」の「2」→ 10）。
    func testPartialSelectionDelete() {
        var field = setReps(120)
        field.focus()
        field.select(NSRange(location: 1, length: 1), "")
        XCTAssertEqual(field.text, "10")
        field.leave()
        XCTAssertEqual(field.value, 10)
    }

    /// 「62.5」の「2.5」を選んで「0」を貼ると 60。
    func testPartialSelectionPasteDecimal() {
        var field = setWeight(62.5)
        field.focus()
        field.select(NSRange(location: 1, length: 3), "0")
        XCTAssertEqual(field.value, 60)
    }

    // MARK: - 同じ数字

    /// 「55」の末尾・先頭・途中にカーソルのまま「5」を打っても、最初の入力なので 5（555 にならない）。
    func testTypingSameDigitAtCaretReplaces() {
        for location in [0, 1, 2] {
            var field = setReps(55)
            field.focus()
            field.atCaret("5", at: location)
            XCTAssertEqual(field.value, 5, "位置 \(location)")
        }
    }

    // MARK: - 削除

    /// 全選択して消すと空欄。離れると元の数字。明示の 0 を打てば 0。
    func testSelectAllDeleteRestoresAndExplicitZeroKept() {
        var field = setReps(55)
        field.focus()
        field.selectAll("")
        XCTAssertEqual(field.value, 55)
        field.leave()
        XCTAssertEqual(field.value, 55)

        field.focus()
        field.selectAll("")
        field.atCaret("0")
        XCTAssertEqual(field.value, 0)
        field.leave()
        XCTAssertEqual(field.value, 0)
        XCTAssertEqual(field.text, "")   // 0 はプレースホルダーで出す
    }

    /// 2回目以降の削除は普通に1文字ずつ。空にすれば編集開始時の値へ戻る。
    func testLaterDeletionsAreNormal() {
        var field = setReps(55)
        field.focus()
        field.atCaret("6")
        field.atCaret("1")
        field.backspace()
        XCTAssertEqual(field.value, 6)
        field.backspace()
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(field.value, 55)
    }

    /// 未設定の目標は、打ってから空欄に戻せば未設定のまま（0 にしない）。明示の 0 は 0。
    func testRoutineUnsetStaysUnset() {
        var field = routineReps(nil)
        field.focus()
        field.atCaret("8")
        field.selectAll("")
        field.leave()
        XCTAssertNil(field.value)

        field.focus()
        field.atCaret("0")
        field.leave()
        XCTAssertEqual(field.value, .some(0))
    }

    // MARK: - 欄外タップ・フォーカス移動・保存

    /// 欄外タップ（欄を離れる）で、表示は確定した値に揃う。空欄のまま離れれば元の値。
    func testOutsideTapShowsCommittedValue() {
        var field = setWeight(62.5)
        field.focus()
        field.selectAll("60")
        XCTAssertEqual(field.value, 60)
        field.leave()
        XCTAssertEqual(field.text, "60")

        field.focus()
        field.backspace()
        field.leave()
        XCTAssertEqual(field.text, "60")
        XCTAssertEqual(field.value, 60)
    }

    /// 重量から回数へフォーカスを移すと、前の欄は確定し、次の欄はまた最初の入力で置き換える。
    func testFocusMoveBetweenFields() {
        var weight = setWeight(55)
        var reps = setReps(10)
        weight.focus()
        weight.selectAll("50")
        // 回数の欄をタップ: 重量の欄が先に離れ、回数の欄に入る
        weight.leave()
        reps.focus()
        reps.atCaret("8")
        reps.leave()
        XCTAssertEqual(weight.value, 50)
        XCTAssertEqual(reps.value, 8)

        // 戻っても、前の編集の「最初の入力」は持ち越さない
        weight.focus()
        weight.atCaret("4")
        XCTAssertEqual(weight.value, 4)
    }

    /// 編集の途中で保存しても、全選択貼付の値がそのまま保存される。空欄の途中で保存しても元の値。
    @MainActor
    func testSaveDuringEditingStoresCorrectValue() throws {
        let container = try ModelContainer(
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let store = WorkoutStore(context: context)
        let exercise = Exercise(catalogId: "X", name: "A", category: .chest, tool: .machine,
                                partDetail: "", recordType: .weightReps, mets: 4)
        context.insert(exercise)
        let session = store.makeSession(on: Date())
        let item = try store.addExercise(exercise, to: session)
        let set = store.sets(of: item)[0]
        set.reps = 55
        XCTAssertTrue(store.save())

        var field = setReps(set.reps)
        field.onValue = { set.reps = $0 }
        field.focus()
        field.selectAll("550")
        XCTAssertTrue(store.save())   // 欄を離れる前に保存へ進んでも
        XCTAssertEqual(store.sets(of: item)[0].reps, 550)

        field.selectAll("")
        XCTAssertTrue(store.save())
        XCTAssertEqual(store.sets(of: item)[0].reps, 55)   // 空欄の途中値は保存しない

        field.selectAll("5")
        field.leave()
        XCTAssertTrue(store.save())
        XCTAssertEqual(store.sets(of: item)[0].reps, 5)
    }

    // MARK: - 範囲が文字の外

    /// 範囲が文字の外なら変更しない（欄も値もそのまま）。
    func testOutOfBoundsRangeIsIgnored() {
        var edit = NumericFieldEdit<Int>()
        edit.begin(55, replacesOnFirstInput: true)
        XCTAssertNil(edit.apply(NumericTextChange(text: "55", range: NSRange(location: 5, length: 1),
                                                  replacement: "1", hadSelection: true)))
        XCTAssertTrue(edit.replacesOnInput)
    }
}
