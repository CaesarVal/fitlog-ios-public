import XCTest
import SwiftData
@testable import FitLog

/// S04/S06 の種目選択と追加をテストする（SPEC.md §3 S04・S06）。
final class MenuSelectTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: WorkoutStore!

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

    private func exercise(_ name: String, _ part: BodyPart, favorite: Bool = false, hidden: Bool = false) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: part, tool: .machine, partDetail: "",
                            recordType: .weightReps, mets: 4, isFavorite: favorite, isHidden: hidden)
        context.insert(item)
        return item
    }

    /// 絞り込み: 部位・お気に入り・検索。非表示の種目は出さない。
    func testMenuFilter() throws {
        let bench = exercise("ベンチプレス", .chest, favorite: true)
        let fly = exercise("ダンベルフライ", .chest)
        let squat = exercise("スクワット", .legs, favorite: true)
        let hidden = exercise("ベンチプレス（旧）", .chest, hidden: true)
        let all = [bench, fly, squat, hidden]
        XCTAssertEqual(MenuFilter.apply(all, search: "", category: nil, favoritesOnly: false).map(\.name),
                       ["ベンチプレス", "ダンベルフライ", "スクワット"])
        XCTAssertEqual(MenuFilter.apply(all, search: "", category: .chest, favoritesOnly: false).count, 2)
        XCTAssertEqual(MenuFilter.apply(all, search: "", category: nil, favoritesOnly: true).map(\.name),
                       ["ベンチプレス", "スクワット"])
        XCTAssertEqual(MenuFilter.apply(all, search: " ベンチ ", category: nil, favoritesOnly: false).map(\.name),
                       ["ベンチプレス"])
    }

    /// 実施回数は終了したセッションの数。同じセッションで2回行っても1回と数える。
    func testUsageCounts() throws {
        let bench = exercise("ベンチプレス", .chest)
        let squat = exercise("スクワット", .legs)
        for _ in 0..<2 {
            let session = store.makeSession()
            try store.addExercise(bench, to: session)
            try store.addExercise(bench, to: session)
            store.start(session)
            store.finish(session)
        }
        let planned = store.makeSession()
        try store.addExercise(squat, to: planned)
        store.save()
        let counts = store.usageCounts()
        XCTAssertEqual(counts[bench.id], 2)
        XCTAssertNil(counts[squat.id])
    }

    /// 追加は選んだ順。同じ日の予定のセッションがあればそこへ足し、新しく作らない。
    func testAddExercisesReusesPlannedSession() throws {
        let bench = exercise("ベンチプレス", .chest)
        let squat = exercise("スクワット", .legs)
        let fly = exercise("ダンベルフライ", .chest)
        let day = Date()
        let first = try store.addExercises([squat, bench], on: day)
        let second = try store.addExercises([fly], on: day)
        store.save()
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(store.exercises(in: first).map(\.exerciseId), [squat.id, bench.id, fly.id])
        XCTAssertEqual(store.sessions(on: day).count, 1)
    }

    /// 実施中や終了済みのセッションには足さず、新しい予定のセッションを作る。
    func testAddExercisesDoesNotReuseStartedSession() throws {
        let bench = exercise("ベンチプレス", .chest)
        let day = Date()
        let started = try store.addExercises([bench], on: day)
        store.start(started)
        let next = try store.addExercises([bench], on: day)
        XCTAssertNotEqual(started.id, next.id)
        XCTAssertEqual(next.status, .planned)
    }

    /// 追加のあとは S04/S06 を閉じてトレーニング編集へ。ホームより手前の画面は残す。
    func testNavigatorShowWorkoutReplacesPickers() throws {
        let navigator = AppNavigator()
        let day = Date()
        navigator.push(.notificationSettings)
        navigator.push(.addTraining(day: day))
        navigator.push(.menuSelect(day: day))
        let id = UUID()
        navigator.showWorkout(sessionId: id)
        XCTAssertEqual(navigator.path, [.notificationSettings, .workout(sessionId: id)])
    }
}
