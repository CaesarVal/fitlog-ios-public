import XCTest
import SwiftData
import UserNotifications
@testable import FitLog

/// S10 種目詳細・S11 種目メニュー・休憩タイマー通知をテストする（SPEC.md §3 S10・S11、§8）。
final class ExerciseDetailTests: XCTestCase {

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
            for: Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self, NotificationSetting.self,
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

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 18))!
    }

    private func exercise(_ name: String, rest: Int = 60) -> Exercise {
        let item = Exercise(catalogId: "X", name: name, category: .triceps, tool: .machine,
                            partDetail: "上腕三頭筋", recordType: .weightReps, mets: 4.5, defaultRestSec: rest)
        context.insert(item)
        return item
    }

    /// sets は（重量, 回数, 完了）。
    @discardableResult
    private func record(_ master: Exercise, on date: Date, _ sets: [(Double, Int, Bool)],
                        status: SessionStatus = .completed) throws -> WorkoutExercise {
        let session = store.makeSession(on: date)
        if status != .planned { store.start(session, at: date) }
        if status == .completed { store.finish(session, at: date.addingTimeInterval(1800)) }
        let item = try store.addExercise(master, to: session)
        let first = try store.fetchSets(of: item)[0]
        first.weightKg = sets[0].0; first.reps = sets[0].1; first.isCompleted = sets[0].2
        for (weight, reps, done) in sets.dropFirst() {
            let set = try store.addSet(to: item)
            set.weightKg = weight; set.reps = reps; set.isCompleted = done
        }
        store.save()
        return item
    }

    // MARK: - S10 記録

    /// 最高記録は完了セットだけから。SPEC の例（35kg×15回 → 最大RM 48.125、最大ボリューム 525）。日は古い順。
    func testExerciseStatsBestRecords() throws {
        let press = exercise("プレスダウン")
        try record(press, on: day(9), [(35, 15, true), (40, 8, true), (60, 10, false)])
        try record(press, on: day(5), [(30, 12, true)])
        try record(press, on: day(11), [(50, 10, true)], status: .inProgress)   // 実施中は入れない

        let stats = try store.exerciseStats(exerciseId: press.id)
        XCTAssertEqual(stats.days.count, 2)
        XCTAssertEqual(stats.days.map { calendar.component(.day, from: $0.date) }, [5, 9])
        XCTAssertEqual(stats.bestRM, 48.125, accuracy: 0.0001)
        XCTAssertEqual(stats.bestWeight, 40)
        XCTAssertEqual(stats.bestSetVolume, 525)
        XCTAssertEqual(stats.days[1].volumeKg, 35 * 15 + 40 * 8)
        XCTAssertEqual(ExerciseText.kg(48.125), "48.13")
        XCTAssertEqual(ExerciseText.kg(35), "35")
        XCTAssertEqual(ExerciseText.kg(57.5), "57.5")
    }

    /// 右軸（最大ボリューム）は最大RMの目盛りへ縮めて描き、目盛りの文字は元の値に戻す。
    func testChartScale() throws {
        let press = exercise("プレスダウン")
        try record(press, on: day(9), [(35, 15, true)])
        let scale = ExerciseChartScale(days: try store.exerciseStats(exerciseId: press.id).days)
        XCTAssertEqual(scale.toLeft(525), 48.125, accuracy: 0.0001)
        XCTAssertEqual(scale.toRight(48.125), 525, accuracy: 0.0001)
    }

    // MARK: - S10 設定

    /// データを移行すると、その種目の記録がすべて移行先の種目の記録になる。
    func testMigrateRecords() throws {
        let from = exercise("プレスダウン"), to = exercise("ケーブルプレスダウン")
        try record(from, on: day(5), [(30, 12, true)])
        try record(from, on: day(9), [(35, 15, true)])
        XCTAssertEqual(store.migrateRecordsAndSave(from: from, to: to), 2)
        XCTAssertTrue(try store.exerciseStats(exerciseId: from.id).days.isEmpty)
        XCTAssertEqual(try store.exerciseStats(exerciseId: to.id).days.count, 2)
        XCTAssertNil(store.migrateRecordsAndSave(from: to, to: to))
    }

    /// 非表示にしても過去の記録は残る。お気に入りは切り替わる。
    func testHideAndFavorite() throws {
        let press = exercise("プレスダウン")
        try record(press, on: day(9), [(35, 15, true)])
        XCTAssertTrue(store.toggleFavoriteAndSave(press))
        XCTAssertTrue(press.isFavorite)
        XCTAssertTrue(store.hideAndSave(press))
        XCTAssertTrue(press.isHidden)
        XCTAssertEqual(try store.exerciseStats(exerciseId: press.id).days.count, 1)
        XCTAssertTrue(MenuFilter.apply([press], search: "", category: nil, favoritesOnly: false).isEmpty)
    }

    // MARK: - S11

    /// 休憩時間の変更と、メニュー交換（セットは残し、休憩時間は新しい種目の初期値）。
    func testRestAndReplace() throws {
        let press = exercise("プレスダウン", rest: 60), curl = exercise("カール", rest: 120)
        let item = try record(press, on: day(12), [(35, 15, false)], status: .planned)
        XCTAssertTrue(store.setRestAndSave(item, seconds: 90))
        XCTAssertEqual(item.restSec, 90)
        XCTAssertEqual(store.replaceExerciseAndSave(item, with: curl, expected: .keepsSets(count: 1)), .replaced)
        XCTAssertEqual(item.exerciseId, curl.id)
        XCTAssertEqual(item.restSec, 120)
        XCTAssertEqual(try store.fetchSets(of: item).map(\.weightKg), [35])
        XCTAssertEqual(RestOptions.seconds.first, 0)
        XCTAssertEqual(RestOptions.seconds.last, 300)
    }

    /// スーパーセット：組を作る・相手の組に加わる・外す（1件だけ残れば組を解く）。
    func testSuperset() throws {
        let a = exercise("A"), b = exercise("B"), c = exercise("C")
        let session = store.makeSession(on: day(12))
        let ia = try store.addExercise(a, to: session)
        let ib = try store.addExercise(b, to: session)
        let ic = try store.addExercise(c, to: session)
        store.save()

        XCTAssertTrue(store.addSupersetAndSave(ia, with: ib))
        XCTAssertNotNil(ia.supersetGroupId)
        XCTAssertEqual(ia.supersetGroupId, ib.supersetGroupId)
        XCTAssertTrue(store.addSupersetAndSave(ic, with: ib))
        XCTAssertEqual(ic.supersetGroupId, ia.supersetGroupId)

        XCTAssertTrue(store.removeSupersetAndSave(ic))
        XCTAssertNil(ic.supersetGroupId)
        XCTAssertNotNil(ia.supersetGroupId)
        XCTAssertTrue(store.removeSupersetAndSave(ia))
        XCTAssertNil(ia.supersetGroupId)
        XCTAssertNil(ib.supersetGroupId)   // 1件だけになったので組を解く

        let other = store.makeSession(on: day(13))
        let id = try store.addExercise(a, to: other)
        XCTAssertFalse(store.addSupersetAndSave(id, with: ib))   // 別のトレーニングとは組めない
    }

    /// 保存に失敗したら変更を取り消す。
    func testRestSaveFailureRollsBack() throws {
        let press = exercise("プレスダウン", rest: 60)
        let item = try record(press, on: day(12), [(35, 15, false)], status: .planned)
        var failing = store!
        var calls = 0
        failing.saveHandler = {
            calls += 1
            if calls == 2 { throw CocoaError(.fileWriteUnknown) }
            try self.context.save()
        }
        XCTAssertFalse(failing.setRestAndSave(item, seconds: 120))
        XCTAssertEqual(item.restSec, 60)
    }

    // MARK: - 休憩タイマー通知

    /// 許可の返事を、テストが決めたときまで待たせられる通知センター。
    @MainActor
    private final class FakeCenter: NotificationScheduling {
        var authorized = true
        var holdAuthorization = false
        var added: [UNNotificationRequest] = []
        var removed: [String] = []
        private var waiting: [CheckedContinuation<Bool, Never>] = []
        var waitingCount: Int { waiting.count }

        nonisolated func requestAuthorization() async -> Bool { await authorize() }
        private func authorize() async -> Bool {
            guard holdAuthorization else { return authorized }
            return await withCheckedContinuation { waiting.append($0) }
        }
        /// 待たせている許可の返事を、古い順に1件返す。
        func answerNext(_ granted: Bool) { waiting.removeFirst().resume(returning: granted) }
        nonisolated func add(_ request: UNNotificationRequest) async throws { await record(request) }
        private func record(_ request: UNNotificationRequest) { added.append(request) }
        nonisolated func removePending(identifiers: [String]) {
            MainActor.assumeIsolated { removed.append(contentsOf: identifiers) }
        }
        /// 取り除かれずに残っている予約。
        var pendingIds: [String] { added.map(\.identifier).filter { !removed.contains($0) } }
        nonisolated func pendingIdentifiers() async -> [String] { await currentPending() }
        private func currentPending() -> [String] { pendingIds }
    }

    /// 待たせた処理が許可待ちに入るまで進める。
    @MainActor
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { await Task.yield() }
    }

    /// 終了時刻に1件だけ予約する。文面と識別子。
    @MainActor
    func testRestNotificationSchedules() async {
        let center = FakeCenter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let notifier = RestNotifier(center: center, now: { start })
        let ok = await notifier.schedule(until: start.addingTimeInterval(90), exerciseName: "プレスダウン", enabled: true)
        XCTAssertTrue(ok)
        XCTAssertEqual(center.added.count, 1)
        let request = center.added[0]
        XCTAssertTrue(request.identifier.hasPrefix(RestNotifier.identifierPrefix))
        XCTAssertEqual((request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval, 90)
        XCTAssertEqual(request.content.title, "休憩終了")
        XCTAssertEqual(request.content.body, "プレスダウンの次のセットを始めましょう。")
        notifier.cancel()
        XCTAssertTrue(center.pendingIds.isEmpty)
    }

    /// 許可を待った時間を差し引いて、終了時刻に合わせる。待つ間に終了時刻を過ぎたら出さない。
    @MainActor
    func testRestNotificationSubtractsAuthorizationWait() async {
        let center = FakeCenter()
        center.holdAuthorization = true
        let start = Date(timeIntervalSince1970: 1_000_000)
        var clock = start
        let notifier = RestNotifier(center: center, now: { clock })

        let task = Task { await notifier.schedule(until: start.addingTimeInterval(90), exerciseName: nil, enabled: true) }
        await waitUntil { center.waitingCount == 1 }
        clock = start.addingTimeInterval(30)          // 許可の画面で30秒待った
        center.answerNext(true)
        let ok = await task.value
        XCTAssertTrue(ok)
        XCTAssertEqual((center.added.last?.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval, 60)

        let late = Task { await notifier.schedule(until: clock.addingTimeInterval(10), exerciseName: nil, enabled: true) }
        await waitUntil { center.waitingCount == 1 }
        clock = clock.addingTimeInterval(20)          // 待つ間に終了時刻を過ぎた
        center.answerNext(true)
        let lateOk = await late.value
        XCTAssertFalse(lateOk)
        XCTAssertEqual(center.added.count, 1)
    }

    /// 許可を待つ間に取り消したら、あとで許可が返っても予約しない。
    @MainActor
    func testCancelDuringAuthorizationDropsStaleSchedule() async {
        let center = FakeCenter()
        center.holdAuthorization = true
        let start = Date(timeIntervalSince1970: 1_000_000)
        let notifier = RestNotifier(center: center, now: { start })
        let task = Task { await notifier.schedule(until: start.addingTimeInterval(60), exerciseName: nil, enabled: true) }
        await waitUntil { center.waitingCount == 1 }
        notifier.cancel()
        center.answerNext(true)
        let ok = await task.value
        XCTAssertFalse(ok)
        XCTAssertTrue(center.added.isEmpty)
    }

    /// 新しい休憩を始めたら、前の休憩の予約処理があとから終わっても登録しない（新しい予約だけが残る）。
    @MainActor
    func testNewRestSupersedesOlderSchedule() async {
        let center = FakeCenter()
        center.holdAuthorization = true
        let start = Date(timeIntervalSince1970: 1_000_000)
        let notifier = RestNotifier(center: center, now: { start })
        let old = Task { await notifier.schedule(until: start.addingTimeInterval(60), exerciseName: "A", enabled: true) }
        await waitUntil { center.waitingCount == 1 }
        let new = Task { await notifier.schedule(until: start.addingTimeInterval(120), exerciseName: "B", enabled: true) }
        await waitUntil { center.waitingCount == 2 }
        center.answerNext(true)   // 古い方の許可が先に返る
        center.answerNext(true)
        let oldOk = await old.value
        let newOk = await new.value
        XCTAssertFalse(oldOk)
        XCTAssertTrue(newOk)
        XCTAssertEqual(center.pendingIds.count, 1)
        XCTAssertEqual(center.added.first { center.pendingIds.contains($0.identifier) }?.content.body,
                       "Bの次のセットを始めましょう。")
    }

    /// 設定オフ・0秒・許可なしでは予約しない。
    @MainActor
    func testRestNotificationSkips() async {
        let center = FakeCenter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let notifier = RestNotifier(center: center, now: { start })
        let off = await notifier.schedule(until: start.addingTimeInterval(60), exerciseName: nil, enabled: false)
        let zero = await notifier.schedule(until: start, exerciseName: nil, enabled: true)
        let none = await notifier.schedule(until: nil, exerciseName: nil, enabled: true)
        center.authorized = false
        let denied = await notifier.schedule(until: start.addingTimeInterval(60), exerciseName: nil, enabled: true)
        XCTAssertFalse(off); XCTAssertFalse(zero); XCTAssertFalse(none); XCTAssertFalse(denied)
        XCTAssertTrue(center.added.isEmpty)
    }

    // MARK: - レビュー対応（334683a）

    /// 同じ日に完了したセッションが2つあれば、1日分に合算する。
    func testExerciseStatsMergesSameDaySessions() throws {
        let press = exercise("プレスダウン")
        try record(press, on: day(9), [(35, 15, true)])
        try record(press, on: day(9).addingTimeInterval(3 * 3600), [(40, 10, true)])
        try record(press, on: day(10), [(30, 12, true)])
        let stats = try store.exerciseStats(exerciseId: press.id, calendar: calendar)
        XCTAssertEqual(stats.days.count, 2)
        XCTAssertEqual(stats.days[0].sets.map(\.weightKg), [35, 40])
        XCTAssertEqual(stats.days[0].volumeKg, 35 * 15 + 40 * 10)
        XCTAssertEqual(stats.days[0].maxSetVolume, 525)
        XCTAssertEqual(HistoryText.date(stats.days[0].date, calendar: calendar), "2026.12.09")
    }

    /// 移行の前に、移す件数・予定や実施中の件数・移行先にもとからある件数を数える。
    /// 逆向きに移すと移行先の記録まで移る（だから「元に戻せる」とは案内しない）。
    func testMigrationPreviewAndIrreversibility() throws {
        let a = exercise("A"), b = exercise("B")
        try record(a, on: day(5), [(30, 12, true)])
        try record(a, on: day(12), [(30, 12, false)], status: .planned)
        try record(b, on: day(7), [(40, 10, true)])
        XCTAssertEqual(try store.migrationPreview(from: a, to: b),
                       MigrationPreview(movingItems: 2, movingUnfinished: 1, targetExisting: 1))
        XCTAssertEqual(store.migrateRecordsAndSave(from: a, to: b), 2)
        XCTAssertEqual(store.migrateRecordsAndSave(from: b, to: a), 3)   // B にもとからあった記録まで移る
        let message = MigrationText.message(MigrationPreview(movingItems: 2, movingUnfinished: 1, targetExisting: 1),
                                            source: "A", target: "B")
        XCTAssertTrue(message.contains("元に戻せません"))
        XCTAssertTrue(message.contains("もとからある記録1件"))
        XCTAssertTrue(message.contains("予定・実施中の記録"))
        XCTAssertFalse(message.contains("元に戻すには"))
    }

    /// メニュー交換：空のセットだけなら確認なし、同じ記録タイプは入力を引き継ぎ、違う記録タイプは値と完了を消す。
    func testReplaceEffectAndRecordTypeChange() throws {
        let press = exercise("プレスダウン", rest: 60)
        let curl = exercise("カール", rest: 120)
        let bike = Exercise(catalogId: "X", name: "バイク", category: .cardio, tool: .machine,
                            partDetail: "", recordType: .timeKcal, mets: 6)
        context.insert(bike)
        let blank = try record(press, on: day(12), [(0, 0, false)], status: .planned)
        XCTAssertEqual(try store.replaceEffect(blank, with: bike), .untouched)

        let item = try record(press, on: day(12), [(35, 15, true), (40, 8, false)], status: .inProgress)
        XCTAssertEqual(try store.replaceEffect(item, with: curl), .keepsSets(count: 2))
        XCTAssertEqual(try store.replaceEffect(item, with: bike), .clearsSets(count: 2))

        XCTAssertEqual(store.replaceExerciseAndSave(item, with: bike, expected: .clearsSets(count: 2)), .replaced)
        let sets = try store.fetchSets(of: item)
        XCTAssertEqual(sets.count, 2)
        XCTAssertTrue(sets.allSatisfy { $0.weightKg == 0 && $0.reps == 0 && !$0.isCompleted && $0.completedAt == nil })
        XCTAssertTrue(ReplaceText.message(.clearsSets(count: 2), to: "バイク").contains("消します"))
        XCTAssertTrue(ReplaceText.message(.keepsSets(count: 2), to: "カール").contains("そのまま"))
    }

    /// 記録タイプの違う交換で保存に失敗したら、種目もセットの値も元に戻す。
    func testReplaceSaveFailureRestoresSets() throws {
        let press = exercise("プレスダウン", rest: 60)
        let bike = Exercise(catalogId: "X", name: "バイク", category: .cardio, tool: .machine,
                            partDetail: "", recordType: .timeKcal, mets: 6)
        context.insert(bike)
        let item = try record(press, on: day(12), [(35, 15, true)], status: .inProgress)
        var failing = store!
        var calls = 0
        failing.saveHandler = {
            calls += 1
            if calls == 2 { throw CocoaError(.fileWriteUnknown) }
            try self.context.save()
        }
        XCTAssertEqual(failing.replaceExerciseAndSave(item, with: bike, expected: .clearsSets(count: 1)), .saveFailed)
        XCTAssertEqual(item.exerciseId, press.id)
        let set = try store.fetchSets(of: item)[0]
        XCTAssertEqual(set.weightKg, 35)
        XCTAssertEqual(set.reps, 15)
        XCTAssertTrue(set.isCompleted)
    }

    /// 2種目のスーパーセットから片方を削除したら、残りの組も解く。3種目なら残りの2種目は組のまま。
    func testDeletingSupersetMemberDissolvesPair() throws {
        let a = exercise("A"), b = exercise("B"), c = exercise("C")
        let session = store.makeSession(on: day(12))
        let ia = try store.addExercise(a, to: session)
        let ib = try store.addExercise(b, to: session)
        store.save()
        XCTAssertTrue(store.addSupersetAndSave(ia, with: ib))
        XCTAssertTrue(store.deleteExerciseAndSave(ib))
        XCTAssertNil(ia.supersetGroupId)

        let ic = try store.addExercise(c, to: session)
        let id = try store.addExercise(b, to: session)
        store.save()
        XCTAssertTrue(store.addSupersetAndSave(ia, with: ic))
        XCTAssertTrue(store.addSupersetAndSave(id, with: ic))
        XCTAssertTrue(store.deleteExerciseAndSave(id))
        XCTAssertNotNil(ia.supersetGroupId)
        XCTAssertEqual(ia.supersetGroupId, ic.supersetGroupId)
    }

    // MARK: - レビュー対応（eb9282c）

    /// 今の種目のマスタがなければ、影響を推測せずに throw し、交換もしない（入力は消えない）。
    func testReplaceAbortsWhenMasterMissing() throws {
        let press = exercise("プレスダウン")
        let bike = Exercise(catalogId: "X", name: "バイク", category: .cardio, tool: .machine,
                            partDetail: "", recordType: .timeKcal, mets: 6)
        context.insert(bike)
        let item = try record(press, on: day(12), [(35, 15, true)], status: .inProgress)
        context.delete(press)
        store.save()
        XCTAssertThrowsError(try store.replaceEffect(item, with: bike)) { error in
            XCTAssertEqual(error as? WorkoutStore.ReplaceError, .missingMaster)
        }
        XCTAssertEqual(store.replaceExerciseAndSave(item, with: bike, expected: .keepsSets(count: 1)), .aborted)
        let set = try store.fetchSets(of: item)[0]
        XCTAssertEqual(set.weightKg, 35)
        XCTAssertTrue(set.isCompleted)
        XCTAssertNotEqual(item.exerciseId, bike.id)
    }

    /// 確認したあとで記録が変わった（影響が確認時と違う）なら、何も変えずに中止する。
    func testReplaceAbortsWhenEffectChangedAfterConfirmation() throws {
        let press = exercise("プレスダウン", rest: 60)
        let curl = exercise("カール", rest: 120)
        let bike = Exercise(catalogId: "X", name: "バイク", category: .cardio, tool: .machine,
                            partDetail: "", recordType: .timeKcal, mets: 6)
        context.insert(bike)
        let item = try record(press, on: day(12), [(0, 0, false)], status: .inProgress)
        // 空のセットだけと判断したあとで入力された
        let set = try store.fetchSets(of: item)[0]
        set.weightKg = 40; set.reps = 8
        XCTAssertEqual(store.replaceExerciseAndSave(item, with: bike, expected: .untouched), .aborted)
        XCTAssertEqual(set.weightKg, 40)
        XCTAssertEqual(item.exerciseId, press.id)
        XCTAssertEqual(item.restSec, 60)
        // セット数が変わった
        XCTAssertTrue(store.addSetAndSave(to: item))
        XCTAssertEqual(store.replaceExerciseAndSave(item, with: curl, expected: .keepsSets(count: 1)), .aborted)
        XCTAssertEqual(item.exerciseId, press.id)
        XCTAssertEqual(store.replaceExerciseAndSave(item, with: curl, expected: .keepsSets(count: 2)), .replaced)
    }

    /// 移す記録が0件なら「移す記録がありません」だけ、1件以上なら確認だけ（同時には出さない）。
    func testMigrationPromptIsExclusive() throws {
        let a = exercise("A"), b = exercise("B")
        try record(b, on: day(7), [(40, 10, true)])
        let empty = try store.migrationPreview(from: a, to: b)
        XCTAssertEqual(empty.movingItems, 0)
        XCTAssertEqual(MigrationText.prompt(for: empty), .nothingToMove)
        try record(a, on: day(8), [(30, 12, true)])
        XCTAssertEqual(MigrationText.prompt(for: try store.migrationPreview(from: a, to: b)), .confirm)
    }

    /// 編集画面を閉じて開き直した（別のインスタンス・以前の起動）あとでも、残っている休憩通知を取り消せる。
    @MainActor
    func testCancelRemovesScheduleFromEarlierInstance() async {
        let center = FakeCenter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = RestNotifier(center: center, now: { start })
        let scheduled = await first.schedule(until: start.addingTimeInterval(60), exerciseName: nil, enabled: true)
        XCTAssertTrue(scheduled)
        XCTAssertEqual(center.pendingIds.count, 1)

        let reopened = RestNotifier(center: center, now: { start })   // 開き直した画面・次の起動
        reopened.cancel()
        await reopened.sweepTask?.value
        XCTAssertTrue(center.pendingIds.isEmpty)
    }

    /// 別のインスタンスの予約と識別子が重ならず、新しい休憩を始めると前の予約は残らない。
    @MainActor
    func testIdentifiersDoNotCollideAcrossInstances() async {
        let center = FakeCenter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = RestNotifier(center: center, now: { start })
        let second = RestNotifier(center: center, now: { start })
        _ = await first.schedule(until: start.addingTimeInterval(60), exerciseName: "A", enabled: true)
        _ = await second.schedule(until: start.addingTimeInterval(90), exerciseName: "B", enabled: true)
        XCTAssertEqual(Set(center.added.map(\.identifier)).count, 2)
        XCTAssertEqual(center.pendingIds.count, 1)
        XCTAssertEqual(center.added.first { center.pendingIds.contains($0.identifier) }?.content.body,
                       "Bの次のセットを始めましょう。")
        XCTAssertTrue(RestNotifier.shared === RestNotifier.shared)
    }

    /// 通知の設定（S23）。設定がなければオン。
    func testNotificationSettingDefault() throws {
        XCTAssertTrue(store.restTimerNotificationEnabled())
        context.insert(NotificationSetting(restTimerEnabled: false))
        store.save()
        XCTAssertFalse(store.restTimerNotificationEnabled())
    }
}
