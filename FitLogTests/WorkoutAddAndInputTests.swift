import XCTest
import SwiftData
import AVFoundation
@testable import FitLog

/// 2026-12-16 の本人要望3点をテストする。
/// 1. トレーニング画面（S08/S09）から種目を足す（メニュー・履歴）。足した種目は末尾に入り、ほかの記録は変えない
/// 2. 数字の欄は、最初に打った文字で元の数字を置き換える。何も打たなければ元のまま
/// 3. モーション動画を再生しても、ほかのアプリの音楽を止めない（音楽に重ねる設定）
final class WorkoutAddAndInputTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: WorkoutStore!
    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return cal
    }()

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        store = WorkoutStore(context: context)
    }

    override func tearDownWithError() throws {
        store = nil
        context = nil
        container = nil
    }

    private func day(_ d: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))!
    }

    private func exercise(_ name: String, _ part: BodyPart = .chest, rest: Int = 90) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: part, tool: .machine,
                            partDetail: "", recordType: .weightReps, mets: 4, defaultRestSec: rest)
        context.insert(item)
        return item
    }

    /// 実施中のトレーニングを1件作る（ベンチプレス 55kg×10、完了済み）。
    private func inProgressWorkout(on date: Date) throws -> (WorkoutSession, Exercise) {
        let bench = exercise("ベンチプレス")
        let session = store.makeSession(on: date)
        store.start(session, at: date)
        let item = try store.addExercise(bench, to: session)
        let set = try store.fetchSets(of: item)[0]
        set.weightKg = 55; set.reps = 10; set.isCompleted = true
        XCTAssertTrue(store.save())
        return (session, bench)
    }

    // MARK: - 1. トレーニング画面から種目を足す

    /// 実施中のトレーニングにメニューから足すと、選んだ順で末尾に入る。状態・開始時刻・入力済みのセットは変わらず、
    /// 同じ日に別の予定の記録も作らない。
    func testAddFromMenuAppendsToOpenWorkout() throws {
        let (session, _) = try inProgressWorkout(on: day(16, hour: 9))
        let startedAt = session.startedAt
        let squat = exercise("スクワット", .legs, rest: 120), row = exercise("ロウ", .back)

        XCTAssertTrue(store.addExercisesAndSave([squat, row], toSessionId: session.id))

        let items = try store.fetchExercises(sessionId: session.id)
        XCTAssertEqual(items.map(\.order), [0, 1, 2])
        XCTAssertEqual(items.map(\.exerciseId).suffix(2), [squat.id, row.id])
        XCTAssertEqual(items[1].restSec, 120)
        XCTAssertEqual(try store.fetchSets(of: items[1]).count, 1)
        XCTAssertEqual(session.status, .inProgress)
        XCTAssertEqual(session.startedAt, startedAt)
        let first = try store.fetchSets(of: items[0])[0]
        XCTAssertEqual(first.weightKg, 55)
        XCTAssertEqual(first.reps, 10)
        XCTAssertTrue(first.isCompleted)
        XCTAssertEqual(try store.fetchSessions(on: day(16), calendar: calendar).count, 1)
    }

    /// 履歴から足すと、重量・回数ごと末尾にコピーされる（完了は外す）。元の記録は変わらない。
    func testAddFromHistoryCopiesToOpenWorkout() throws {
        let deadlift = exercise("デッドリフト", .back)
        let past = store.makeSession(on: day(10))
        store.start(past, at: day(10))
        let pastItem = try store.addExercise(deadlift, to: past)
        let pastSet = try store.fetchSets(of: pastItem)[0]
        pastSet.weightKg = 100; pastSet.reps = 5; pastSet.isCompleted = true
        store.finish(past, at: day(10).addingTimeInterval(1800))
        XCTAssertTrue(store.save())
        let (session, _) = try inProgressWorkout(on: day(16, hour: 9))

        let picked = try store.historySessions().flatMap(\.items).filter { $0.item.exerciseId == deadlift.id }
        XCTAssertTrue(store.copyHistoryAndSave(picked, toSessionId: session.id))

        let items = try store.fetchExercises(sessionId: session.id)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1].exerciseId, deadlift.id)
        XCTAssertEqual(items[1].order, 1)
        let copied = try store.fetchSets(of: items[1])
        XCTAssertEqual(copied.map(\.weightKg), [100])
        XCTAssertEqual(copied.map(\.reps), [5])
        XCTAssertEqual(copied.map(\.isCompleted), [false])
        XCTAssertEqual(session.status, .inProgress)
        // 元の記録はそのまま
        XCTAssertEqual(try store.fetchExercises(sessionId: past.id).count, 1)
        XCTAssertTrue(try store.fetchSets(of: pastItem)[0].isCompleted)
    }

    /// 追加先の記録がなければ何も足さず false。ほかの記録も作らない。
    func testAddToMissingWorkoutChangesNothing() throws {
        let (session, _) = try inProgressWorkout(on: day(16, hour: 9))
        let squat = exercise("スクワット", .legs)

        XCTAssertFalse(store.addExercisesAndSave([squat], toSessionId: UUID()))
        XCTAssertFalse(store.addExercisesAndSave([], toSessionId: session.id))

        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutExercise>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutSession>()).count, 1)
    }

    /// 選択画面で追加したら、選択画面を閉じて同じトレーニング画面へ戻る（二重に積まない）。
    func testReturnToWorkoutNavigation() {
        let id = UUID()
        let navigator = AppNavigator()
        navigator.path = [.workout(sessionId: id), .workoutMenuSelect(sessionId: id)]
        navigator.returnToWorkout(sessionId: id)
        XCTAssertEqual(navigator.path, [.workout(sessionId: id)])

        navigator.path = [.dailyRecords(day: day(16)), .workout(sessionId: id), .workoutHistorySelect(sessionId: id)]
        navigator.returnToWorkout(sessionId: id)
        XCTAssertEqual(navigator.path, [.dailyRecords(day: day(16)), .workout(sessionId: id)])
    }

    // MARK: - 2. 数字の欄は最初の入力で置き換える

    /// 画面の欄と同じ順で、編集開始 → UITextField が知らせる変更（範囲と文字）→ 欄を離れる、を再現する。
    private struct Field {
        var value: Int
        var text: String
        var edit = NumericFieldEdit<Int>()

        init(_ value: Int) {
            self.value = value
            text = value == 0 ? "" : String(value)
        }

        mutating func focus() { edit.begin(value, replacesOnFirstInput: true) }

        /// カーソル（範囲を選んでいない）の位置 at に文字を入れる。at を省けば末尾。
        mutating func type(_ typed: String, at: Int? = nil) {
            let location = at ?? (text as NSString).length
            apply(NumericTextChange(text: text, range: NSRange(location: location, length: 0),
                                    replacement: typed, hadSelection: false))
        }

        /// カーソルの前の1文字を消す（削除キー）。
        mutating func backspace() {
            let length = (text as NSString).length
            apply(NumericTextChange(text: text, range: NSRange(location: max(0, length - 1), length: min(1, length)),
                                    replacement: "", hadSelection: false))
        }

        private mutating func apply(_ change: NumericTextChange) {
            guard let shown = edit.apply(change) else { return }
            text = shown
            if let next = edit.value(for: text, current: value, parse: { Int($0) }), next != value {
                value = next
            }
        }

        mutating func leave() {
            edit.end()
            text = value == 0 ? "" : String(value)
        }
    }

    /// 「55」の欄で「6」「0」と打つと、「5560」ではなく「60」になる。
    func testTypingReplacesExistingNumber() {
        var field = Field(55)
        field.focus()
        field.type("6")
        XCTAssertEqual(field.text, "6")
        XCTAssertEqual(field.value, 6)
        field.type("0")
        XCTAssertEqual(field.text, "60")
        XCTAssertEqual(field.value, 60)
        field.leave()
        XCTAssertEqual(field.value, 60)
    }

    /// 欄の途中や先頭にカーソルがあっても、最初に打った文字だけが残る。カーソル位置に貼っても、貼った文字だけ。
    func testTypingInMiddleAlsoReplaces() {
        var middle = Field(55)
        middle.focus()
        middle.type("6", at: 1)
        XCTAssertEqual(middle.text, "6")

        var head = Field(55)
        head.focus()
        head.type("7", at: 0)
        XCTAssertEqual(head.text, "7")

        var paste = Field(55)
        paste.focus()
        paste.type("120")
        XCTAssertEqual(paste.text, "120")
        XCTAssertEqual(paste.value, 120)
    }

    /// 何も打たずに離れたら、元の数字のまま。
    func testLeavingWithoutTypingKeepsNumber() {
        var field = Field(55)
        field.focus()
        field.leave()
        XCTAssertEqual(field.value, 55)
        XCTAssertEqual(field.text, "55")
    }

    /// 最初の操作が削除なら欄は空になり、そのまま離れれば元の数字に戻る。続けて打てばその数字になる。
    func testDeletingFirstThenLeavingRestoresNumber() {
        var field = Field(55)
        field.focus()
        field.backspace()
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(field.value, 55)
        field.leave()
        XCTAssertEqual(field.value, 55)

        field.focus()
        field.backspace()
        field.type("4")
        XCTAssertEqual(field.value, 4)
    }

    /// 0 の欄（空で表示）は、打った数字がそのまま入る。2回目以降の入力は普通に足される。
    func testZeroFieldTakesTypedNumber() {
        var field = Field(0)
        field.focus()
        field.type("1")
        field.type("2")
        XCTAssertEqual(field.value, 12)
    }

    /// 欄を離れて入り直すと、また最初の入力で置き換える。
    func testRefocusReplacesAgain() {
        var field = Field(55)
        field.focus()
        field.type("6")
        field.leave()
        XCTAssertEqual(field.value, 6)
        field.focus()
        field.type("8")
        XCTAssertEqual(field.value, 8)
    }

    // MARK: - 3. 動画で音楽を止めない

    private final class FakeAudio: AudioCategorySetting {
        var calls: [(AVAudioSession.Category, AVAudioSession.CategoryOptions)] = []
        func setCategory(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) throws {
            calls.append((category, options))
        }
    }

    /// 音の設定は、ほかのアプリの音に重ねる（.ambient + .mixWithOthers）。音楽を止める設定にはしない。
    func testVideoAudioMixesWithOtherApps() {
        let audio = FakeAudio()
        MixingAudio.configure(audio)
        XCTAssertEqual(audio.calls.count, 1)
        XCTAssertEqual(audio.calls.first?.0, .ambient)
        XCTAssertEqual(audio.calls.first?.1.contains(.mixWithOthers), true)
        XCTAssertEqual(audio.calls.first?.1.contains(.duckOthers), false)
    }
}
