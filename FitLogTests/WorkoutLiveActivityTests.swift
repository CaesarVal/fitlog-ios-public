import XCTest
import SwiftData
@testable import FitLog

/// トレーニング中のライブアクティビティ（2026-12-18）をテストする。
/// 記録から作る中身（今の種目・セット数・種目の進み）と、休憩の載せ方、出し入れの状態。
final class WorkoutLiveActivityTests: XCTestCase {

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

    private let start = Date(timeIntervalSince1970: 1_766_000_000)

    private func exercise(_ name: String) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: .chest, tool: .machine,
                            partDetail: "", recordType: .weightReps, mets: 4)
        context.insert(item)
        return item
    }

    /// 実施中のトレーニング。sets は種目ごとの（全セット数, 完了セット数）。
    private func workout(_ entries: [(String, Int, Int)]) throws -> WorkoutSession {
        let session = store.makeSession(on: start)
        store.start(session, at: start)
        for (name, total, done) in entries {
            let item = try store.addExercise(exercise(name), to: session)
            for _ in 1..<max(1, total) { try store.addSet(to: item) }
            for set in try store.fetchSets(of: item).prefix(done) { set.setCompleted(true) }
        }
        return session
    }

    // MARK: - 記録から作る中身

    /// 今の種目は、完了していないセットがある最初の種目。セット数はその種目のもの。
    func testSnapshotPicksFirstUnfinishedExercise() throws {
        let session = try workout([("ベンチプレス", 3, 3), ("スクワット", 4, 1), ("ロウ", 2, 0)])
        let snapshot = try XCTUnwrap(store.liveSnapshot(for: session))
        XCTAssertEqual(snapshot.sessionId, session.id)
        XCTAssertEqual(snapshot.startedAt, start)
        XCTAssertEqual(snapshot.exerciseName, "スクワット")
        XCTAssertEqual(snapshot.exerciseNumber, 2)
        XCTAssertEqual(snapshot.exerciseCount, 3)
        XCTAssertEqual(snapshot.completedSets, 1)
        XCTAssertEqual(snapshot.totalSets, 4)
    }

    /// 全部終わっていれば最後の種目。
    func testSnapshotAllDoneShowsLastExercise() throws {
        let session = try workout([("ベンチプレス", 2, 2), ("ロウ", 3, 3)])
        let snapshot = try XCTUnwrap(store.liveSnapshot(for: session))
        XCTAssertEqual(snapshot.exerciseName, "ロウ")
        XCTAssertEqual(snapshot.exerciseNumber, 2)
        XCTAssertEqual(snapshot.completedSets, 3)
        XCTAssertEqual(snapshot.totalSets, 3)
    }

    /// 種目がなければ 0。開始前・終了済みの記録は表示しない（nil）。
    func testSnapshotWithoutExercisesAndNotInProgress() throws {
        let empty = try workout([])
        let snapshot = try XCTUnwrap(store.liveSnapshot(for: empty))
        XCTAssertNil(snapshot.exerciseName)
        XCTAssertEqual(snapshot.exerciseCount, 0)

        let planned = store.makeSession(on: start)
        XCTAssertNil(try store.liveSnapshot(for: planned))
        store.finish(empty, at: start.addingTimeInterval(600))
        XCTAssertNil(try store.liveSnapshot(for: empty))
    }

    /// アプリが前面に戻ったときは、実施中のトレーニングから作る。なければ nil。
    func testActiveSnapshot() throws {
        XCTAssertNil(try store.activeLiveSnapshot())
        let session = try workout([("ベンチプレス", 2, 0)])
        XCTAssertEqual(try store.activeLiveSnapshot()?.sessionId, session.id)
    }

    // MARK: - 表示する中身

    private func snapshot(_ id: UUID = UUID()) -> WorkoutLiveSnapshot {
        WorkoutLiveSnapshot(sessionId: id, startedAt: start, exerciseName: "スクワット",
                            exerciseNumber: 2, exerciseCount: 3, completedSets: 1, totalSets: 4)
    }

    /// 休憩中なら休憩の範囲を載せ、終わっていれば載せない。
    func testContentStateIncludesRestOnlyWhileResting() {
        let now = start.addingTimeInterval(300)
        let resting = WorkoutLiveActivity.contentState(snapshot: snapshot(), restStartsAt: now,
                                                       restEndsAt: now.addingTimeInterval(120), now: now)
        XCTAssertEqual(resting.restRange, now...now.addingTimeInterval(120))
        XCTAssertEqual(resting.progressText, "セット 1/4・種目 2/3")

        let ended = WorkoutLiveActivity.contentState(snapshot: snapshot(), restStartsAt: now.addingTimeInterval(-200),
                                                     restEndsAt: now.addingTimeInterval(-80), now: now)
        XCTAssertNil(ended.restRange)

        let none = WorkoutLiveActivity.contentState(snapshot: snapshot(), restStartsAt: nil, restEndsAt: nil, now: now)
        XCTAssertNil(none.restRange)
        XCTAssertEqual(none.exerciseName, "スクワット")
    }

    func testProgressTextWithoutExercises() {
        let state = WorkoutActivityAttributes.ContentState(exerciseName: nil, exerciseNumber: 0, exerciseCount: 0,
                                                           completedSets: 0, totalSets: 0, restStartsAt: nil, restEndsAt: nil)
        XCTAssertEqual(state.progressText, "種目がありません")
    }

    // MARK: - 出し入れの状態

    /// 休憩タイマーの終了時刻をそのまま持つ（休憩を始めた時刻は今）。nil で外れる。
    @MainActor
    func testRestEndDateFollowsRestTimer() {
        var now = start
        let live = WorkoutLiveActivity(now: { now }, defaults: isolatedDefaults())
        live.show(snapshot())
        live.setEndDate(start.addingTimeInterval(90))
        XCTAssertEqual(live.restStartsAt, start)
        XCTAssertEqual(live.restEndsAt, start.addingTimeInterval(90))
        now = start.addingTimeInterval(30)
        live.setEndDate(nil)
        XCTAssertNil(live.restStartsAt)
        XCTAssertNil(live.restEndsAt)
    }

    /// 終了したトレーニングの表示だけを消す。ほかのトレーニングの表示は消さない。
    @MainActor
    func testEndOnlyForSameWorkout() {
        let id = UUID()
        let live = WorkoutLiveActivity(now: { self.start }, defaults: isolatedDefaults())
        live.show(snapshot(id))
        live.setEndDate(start.addingTimeInterval(60))
        live.end(sessionId: UUID())
        XCTAssertEqual(live.snapshot?.sessionId, id)
        live.end(sessionId: id)
        XCTAssertNil(live.snapshot)
        XCTAssertNil(live.restEndsAt)
    }

    /// 前面に戻ったとき、裏で終わった休憩は外し、記録の実施中トレーニングに合わせる（なければ消す）。
    @MainActor
    func testForegroundSyncDropsEndedRest() {
        var now = start
        let live = WorkoutLiveActivity(now: { now }, defaults: isolatedDefaults())
        live.show(snapshot())
        live.setEndDate(start.addingTimeInterval(60))
        now = start.addingTimeInterval(120)
        live.syncOnForeground(nil)
        XCTAssertNil(live.snapshot)
        XCTAssertNil(live.restEndsAt)
    }

    // MARK: - 本人が消した表示（2026-12-18 レビュー修正）

    private func isolatedDefaults() -> UserDefaults {
        let name = "WorkoutLiveActivityTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// 表示があれば書き換え、なければ前面のときだけ出す。
    func testDecideUpdatesOrRequests() {
        let id = UUID()
        let fresh = LiveActivityMemory()
        XCTAssertEqual(WorkoutLiveActivity.decide(sessionId: id, hasLive: true, hasDismissed: false, appActive: false,
                                                  memory: fresh).0, .update)
        XCTAssertEqual(WorkoutLiveActivity.decide(sessionId: id, hasLive: false, hasDismissed: false, appActive: true,
                                                  memory: fresh).0, .request)
        XCTAssertEqual(WorkoutLiveActivity.decide(sessionId: id, hasLive: false, hasDismissed: false, appActive: false,
                                                  memory: fresh).0, .none)
    }

    /// 出した表示が一覧から消えた（本人が消した）ら、同じトレーニングの間は出し直さない。
    func testDismissedActivityMissingFromListIsNotRequestedAgain() {
        let id = UUID()
        var memory = LiveActivityMemory(shown: id)
        let first = WorkoutLiveActivity.decide(sessionId: id, hasLive: false, hasDismissed: false, appActive: true,
                                               memory: memory)
        XCTAssertEqual(first.0, .none)
        XCTAssertEqual(first.1.dismissed, [id])
        memory = first.1
        // 前面に戻る・セットを付けるなど、何度書き換えても出し直さない
        for _ in 0..<3 {
            let again = WorkoutLiveActivity.decide(sessionId: id, hasLive: false, hasDismissed: false, appActive: true,
                                                   memory: memory)
            XCTAssertEqual(again.0, .none)
            memory = again.1
        }
    }

    /// 一覧に「消された」表示が残っているときも出し直さない。
    func testDismissedStateIsRemembered() {
        let id = UUID()
        let result = WorkoutLiveActivity.decide(sessionId: id, hasLive: false, hasDismissed: true, appActive: true,
                                                memory: LiveActivityMemory())
        XCTAssertEqual(result.0, .none)
        XCTAssertEqual(WorkoutLiveActivity.decide(sessionId: id, hasLive: false, hasDismissed: false, appActive: true,
                                                  memory: result.1).0, .none)
    }

    /// 別のトレーニングを始めたら出す（前のトレーニングで消したことは持ち越さない）。
    func testNewWorkoutIsShownAfterDismissingPrevious() {
        let old = UUID()
        let next = UUID()
        let result = WorkoutLiveActivity.decide(sessionId: next, hasLive: false, hasDismissed: false, appActive: true,
                                                memory: LiveActivityMemory(shown: nil, dismissed: [old]))
        XCTAssertEqual(result.0, .request)
        XCTAssertTrue(result.1.dismissed.isEmpty)
    }

    /// 消したことは再起動しても覚えている。トレーニングを終えたら忘れる。
    @MainActor
    func testDismissalSurvivesRelaunchAndIsClearedOnEnd() {
        let defaults = isolatedDefaults()
        let id = UUID()
        LiveActivityMemory(shown: nil, dismissed: [id]).save(to: defaults)
        let relaunched = WorkoutLiveActivity(now: { self.start }, defaults: defaults)
        XCTAssertEqual(relaunched.memory.dismissed, [id])
        XCTAssertEqual(WorkoutLiveActivity.decide(sessionId: id, hasLive: false, hasDismissed: false, appActive: true,
                                                  memory: relaunched.memory).0, .none)
        relaunched.show(snapshot(id))
        relaunched.end(sessionId: id)
        XCTAssertTrue(relaunched.memory.dismissed.isEmpty)
        XCTAssertTrue(LiveActivityMemory.load(from: defaults).dismissed.isEmpty)
    }

    // MARK: - 休憩の期限（2026-12-18 レビュー修正）

    /// 休憩中は休憩の終了時刻を表示の期限にする。休憩中でなければ期限なし。
    func testStaleDateIsRestEnd() {
        let now = start.addingTimeInterval(300)
        let resting = WorkoutLiveActivity.contentState(snapshot: snapshot(), restStartsAt: now,
                                                       restEndsAt: now.addingTimeInterval(90), now: now)
        XCTAssertEqual(WorkoutLiveActivity.staleDate(for: resting), now.addingTimeInterval(90))
        let none = WorkoutLiveActivity.contentState(snapshot: snapshot(), restStartsAt: nil, restEndsAt: nil, now: now)
        XCTAssertNil(WorkoutLiveActivity.staleDate(for: none))
    }

    /// アプリが裏で止まり休憩の終わりを書き換えられなくても、表示は時刻と期限で休憩を外す。
    func testVisibleRestRangeSwitchesOffAtRestEnd() {
        let now = start.addingTimeInterval(300)
        let state = WorkoutLiveActivity.contentState(snapshot: snapshot(), restStartsAt: now,
                                                     restEndsAt: now.addingTimeInterval(90), now: now)
        XCTAssertEqual(state.visibleRestRange(isStale: false, now: now.addingTimeInterval(30)),
                       now...now.addingTimeInterval(90))
        XCTAssertNil(state.visibleRestRange(isStale: false, now: now.addingTimeInterval(90)))
        XCTAssertNil(state.visibleRestRange(isStale: true, now: now.addingTimeInterval(30)))
        let none = WorkoutLiveActivity.contentState(snapshot: snapshot(), restStartsAt: nil, restEndsAt: nil, now: now)
        XCTAssertNil(none.visibleRestRange(isStale: false, now: now))
    }
}