import XCTest
import SwiftUI
import UIKit
@testable import FitLog

/// 数字欄の UITextField 部分（NumericTextFieldView.Coordinator）が、変更のたびに
/// 実際の選択範囲・置き換わる範囲・置き換える文字を受け取り、返った文字を欄に出すことをテストする。
@MainActor
final class NumericTextFieldViewTests: XCTestCase {

    /// 選択範囲を指定できる UITextField（キーボードで範囲を選んだ状態を再現する）。
    private final class SelectableField: UITextField {
        var selection: NSRange?

        override var selectedTextRange: UITextRange? {
            get {
                guard let selection,
                      let start = position(from: beginningOfDocument, offset: selection.location),
                      let end = position(from: start, offset: selection.length) else { return super.selectedTextRange }
                return textRange(from: start, to: end)
            }
            set {
                selection = nil
                super.selectedTextRange = newValue
            }
        }
    }

    /// 欄1つ分（UITextField・Coordinator と、画面と同じ NumericFieldEdit の決まり）。
    @MainActor
    private final class Harness {
        let field = SelectableField()
        var text: String
        var value: Int
        var edit = NumericFieldEdit<Int>()
        var changes: [NumericTextChange] = []
        var began = 0, ended = 0
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        var coordinator: NumericTextFieldView.Coordinator!

        init(_ value: Int) {
            self.value = value
            text = value == 0 ? "" : String(value)
            let view = NumericTextFieldView(
                text: Binding(get: { [unowned self] in self.text }, set: { [unowned self] in self.text = $0 }),
                keyboard: .numberPad,
                onBegin: { [unowned self] in
                    self.began += 1
                    self.edit.begin(self.value, replacesOnFirstInput: true)
                },
                onEnd: { [unowned self] in
                    self.ended += 1
                    self.edit.end()
                    self.text = self.value == 0 ? "" : String(self.value)
                },
                onChange: { [unowned self] change in
                    self.changes.append(change)
                    guard let shown = self.edit.apply(change) else { return nil }
                    if let next = self.edit.value(for: shown, current: self.value, parse: { Int($0) }) {
                        self.value = next
                    }
                    return shown
                })
            coordinator = view.makeCoordinator()
            field.delegate = coordinator
            field.text = text
            field.frame = CGRect(x: 0, y: 0, width: 100, height: 40)
            window.addSubview(field)
        }

        /// 編集を始める（欄をタップした）。
        func begin() { coordinator.textFieldDidBeginEditing(field) }

        /// 範囲 range を string に置き換える変更を、UITextField として知らせる。selection は直前に選んでいた範囲（nil ならカーソルだけ）。
        @discardableResult
        func change(_ range: NSRange, _ string: String, selection: NSRange?) -> Bool {
            field.selection = selection
            return coordinator.textField(field, shouldChangeCharactersIn: range, replacementString: string)
        }

        /// 欄を離れる（欄外タップ・別の欄へ移る）。
        func end() { coordinator.textFieldDidEndEditing(field) }
    }

    /// 全選択して「550」を貼る：選択ありとして受け取り、欄も値も 550。UITextField には書き換えさせない。
    func testSelectAllPasteIsReceivedWithSelection() {
        let harness = Harness(55)
        harness.begin()
        let applied = harness.change(NSRange(location: 0, length: 2), "550", selection: NSRange(location: 0, length: 2))
        XCTAssertFalse(applied)
        XCTAssertEqual(harness.changes.last?.hadSelection, true)
        XCTAssertEqual(harness.changes.last?.replacement, "550")
        XCTAssertEqual(harness.field.text, "550")
        XCTAssertEqual(harness.text, "550")
        XCTAssertEqual(harness.value, 550)
    }

    /// カーソルのまま末尾に「0」を打つ：選択なしとして受け取り、最初の入力なので欄は「0」、値は 0。
    func testCaretTypingIsReceivedWithoutSelection() {
        let harness = Harness(55)
        harness.begin()
        harness.change(NSRange(location: 2, length: 0), "0", selection: nil)
        XCTAssertEqual(harness.changes.last?.hadSelection, false)
        XCTAssertEqual(harness.field.text, "0")
        XCTAssertEqual(harness.value, 0)
    }

    /// 全選択して「5」を貼れば 5。カーソルのまま削除キーなら空欄で、離れると元の 55。
    func testSelectAllPaste5VersusBackspace() {
        let pasted = Harness(55)
        pasted.begin()
        pasted.change(NSRange(location: 0, length: 2), "5", selection: NSRange(location: 0, length: 2))
        pasted.end()
        XCTAssertEqual(pasted.value, 5)
        XCTAssertEqual(pasted.field.text, "5")

        let deleted = Harness(55)
        deleted.begin()
        deleted.change(NSRange(location: 1, length: 1), "", selection: nil)
        XCTAssertEqual(deleted.field.text, "")
        deleted.end()
        XCTAssertEqual(deleted.value, 55)
        XCTAssertEqual(deleted.text, "55")
    }

    /// 一部を選んで打つと、その範囲だけ置き換わる（「120」の「2」→「5」で 150）。
    func testPartialSelectionThroughTextField() {
        let harness = Harness(120)
        harness.begin()
        harness.change(NSRange(location: 1, length: 1), "5", selection: NSRange(location: 1, length: 1))
        XCTAssertEqual(harness.field.text, "150")
        XCTAssertEqual(harness.value, 150)
    }

    /// 欄に入る・離れるたびに、編集の始まりと終わりを知らせる。離れると表示は確定した値に揃う。
    func testBeginAndEndAreForwarded() {
        let harness = Harness(55)
        harness.begin()
        harness.change(NSRange(location: 2, length: 0), "6", selection: nil)
        harness.end()
        XCTAssertEqual(harness.began, 1)
        XCTAssertEqual(harness.ended, 1)
        XCTAssertEqual(harness.text, "6")

        // 入り直すと、また最初の入力で置き換える
        harness.begin()
        harness.change(NSRange(location: 1, length: 0), "8", selection: nil)
        XCTAssertEqual(harness.value, 8)
    }

    /// 範囲が文字の外の変更は受け付けない（欄はそのまま）。
    func testOutOfBoundsChangeIsRejected() {
        let harness = Harness(55)
        harness.begin()
        let applied = harness.change(NSRange(location: 9, length: 1), "1", selection: nil)
        XCTAssertFalse(applied)
        XCTAssertEqual(harness.field.text, "55")
        XCTAssertEqual(harness.value, 55)
    }
}
