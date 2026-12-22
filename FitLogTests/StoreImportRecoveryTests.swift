import XCTest
import SwiftData
@testable import FitLog

/// 記録の読み込みの異常系（2026-12-18 レビュー修正）をテストする。
/// 入れ替えの途中で止まった・移せなかった・開けなかったときに元の記録へ戻すこと、
/// 失敗した読み込みを自動ではやり直さないこと（その間の記録を隠さない）、本人が選んだときだけやり直すこと。
final class StoreImportRecoveryTests: XCTestCase {

    private var root: URL!
    private let fm = FileManager.default
    private var current: URL!
    private var base: URL { current.deletingLastPathComponent() }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appending(path: "StoreImportRecoveryTests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        current = root.appending(path: "app/default.store")
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    /// 指定した回目の moveItem・途中経過の書き込み・途中経過の削除を失敗させる。
    private final class FailingMoves: FileManager {
        var failing: ClosedRange<Int>
        /// この段階の途中経過を書こうとしたら失敗させる
        var failJournalPhases: Set<String> = []
        var failRemovingJournal = false
        private(set) var moves = 0
        init(failing: ClosedRange<Int> = 0...0) { self.failing = failing }
        override func moveItem(at srcURL: URL, to dstURL: URL) throws {
            moves += 1
            if failing.contains(moves) { throw CocoaError(.fileWriteUnknown) }
            try super.moveItem(at: srcURL, to: dstURL)
        }
        override func createFile(atPath path: String, contents data: Data?, attributes attr: [FileAttributeKey: Any]? = nil) -> Bool {
            if path.hasSuffix("apply-journal.json"), let data,
               let journal = try? JSONDecoder().decode(StoreImport.Journal.self, from: data),
               failJournalPhases.contains(journal.phase.rawValue) {
                return false
            }
            return super.createFile(atPath: path, contents: data, attributes: attr)
        }
        override func removeItem(at url: URL) throws {
            if failRemovingJournal && url.lastPathComponent == "apply-journal.json" { throw CocoaError(.fileWriteUnknown) }
            try super.removeItem(at: url)
        }
    }

    private struct OpenFailed: Error {}

    @discardableResult
    private func write(_ text: String, _ url: URL) throws -> URL {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func read(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
    }

    private func file(_ suffix: String) -> URL { URL(fileURLWithPath: current.path + suffix) }

    /// 今の記録（本体・-wal・-shm）と、読み込む準備（本体・-wal）を置く。
    private func setUpCurrentAndPending() throws {
        try write("current", file(""))
        try write("current-wal", file("-wal"))
        try write("current-shm", file("-shm"))
        let pending = StoreImport.pendingFolder(for: current)
        try write("imported", pending.appending(path: "default.store"))
        try write("imported-wal", pending.appending(path: "default.store-wal"))
    }

    private func assertCurrentRestored(line: UInt = #line) {
        XCTAssertEqual(read(file("")), "current", line: line)
        XCTAssertEqual(read(file("-wal")), "current-wal", line: line)
        XCTAssertEqual(read(file("-shm")), "current-shm", line: line)
    }

    private func assertHeld(_ reason: StoreImport.ApplyFailure, line: UInt = #line) {
        XCTAssertFalse(StoreImport.hasPending(storeURL: current), "自動でやり直す準備が残っている", line: line)
        XCTAssertEqual(StoreImport.heldFailure(storeURL: current), reason, line: line)
        let held = StoreImport.heldFolder(for: current)
        XCTAssertEqual(read(held.appending(path: "default.store")), "imported", line: line)
        XCTAssertEqual(read(held.appending(path: "default.store-wal")), "imported-wal", line: line)
        XCTAssertNil(StoreImport.readJournal(storeURL: current), "途中経過が残っている", line: line)
    }

    // MARK: - 移せなかった

    /// 置いている途中で移せなくなったら、置いた分を戻し、退避した今の記録を元の場所へ戻す。
    func testMoveFailureHalfwayRestoresCurrent() throws {
        try setUpCurrentAndPending()
        // 今の3つを退避（3回）→ 読み込む本体を置く（4回目）→ -wal を置く（5回目）で失敗
        let failing = FailingMoves(failing: 5...5)
        let result = StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing, open: { _ in })
        XCTAssertEqual(result, .failed(.cannotMove))
        assertCurrentRestored()
        assertHeld(.cannotMove)
    }

    /// 退避の途中で移せなくなっても、今の記録はそろって元の場所にある。
    func testMoveFailureWhileBackingUpRestoresCurrent() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves(failing: 2...2)
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing, open: { _ in }),
                       .failed(.cannotMove))
        assertCurrentRestored()
        assertHeld(.cannotMove)
    }

    /// 失敗した読み込みは、次の起動で自動ではやり直さない（その間に付けた記録を隠さない）。
    func testFailedImportIsNotReappliedAutomatically() throws {
        try setUpCurrentAndPending()
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: FailingMoves(failing: 4...4),
                                                        open: { _ in }), .failed(.cannotMove))
        // 失敗のあとに記録を付けた
        try write("current-with-new-record", file(""))
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .nothing)
        XCTAssertEqual(read(file("")), "current-with-new-record")
    }

    // MARK: - 開けなかった

    /// 置いた記録を開けなければ元の記録に戻す。開いたときにできたファイルは、元の記録に混ぜない（よけて残す）。
    func testOpenFailureRestoresCurrentAndSetsAsideNewSidecars() throws {
        try setUpCurrentAndPending()
        let result = StoreImport.applyPendingIfNeeded(storeURL: current, now: Date(timeIntervalSince1970: 1_766_000_000),
                                                      open: { url in
            // 開こうとして -shm ができた
            try Data("made-by-open".utf8).write(to: URL(fileURLWithPath: url.path + "-shm"))
            throw OpenFailed()
        })
        XCTAssertEqual(result, .failed(.cannotOpen))
        assertCurrentRestored()
        assertHeld(.cannotOpen)
        let discarded = StoreImport.importRoot(for: current)
            .appending(path: "previous-\(StoreImport.stamp(Date(timeIntervalSince1970: 1_766_000_000)))/discarded/default.store-shm")
        XCTAssertEqual(read(discarded), "made-by-open")
    }

    /// 今の記録に -wal がなくても、開いたときにできた -wal は元の記録の横に残さない。
    func testOpenFailureDoesNotLeaveStrayWAL() throws {
        try write("current", file(""))
        try write("imported", StoreImport.pendingFolder(for: current).appending(path: "default.store"))
        let result = StoreImport.applyPendingIfNeeded(storeURL: current, open: { url in
            try Data("stray".utf8).write(to: URL(fileURLWithPath: url.path + "-wal"))
            throw OpenFailed()
        })
        XCTAssertEqual(result, .failed(.cannotOpen))
        XCTAssertEqual(read(file("")), "current")
        XCTAssertFalse(fm.fileExists(atPath: file("-wal").path))
        XCTAssertEqual(StoreImport.heldFailure(storeURL: current), .cannotOpen)
    }

    /// 本物のストアで、壊れた記録を置いても元の記録に戻り、元の記録を開ける。
    func testCorruptStoreRollsBackWithRealStores() throws {
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        do {
            let container = try ModelContainer(for: Schema(FitLogSchema.models), configurations: ModelConfiguration(url: current))
            let context = ModelContext(container)
            context.insert(WorkoutSession(date: Date(timeIntervalSince1970: 1_765_000_000), status: .completed))
            try context.save()
        }
        // SQLite の先頭だけそろえた壊れたファイル
        var corrupt = Data("SQLite format 3\u{0}".utf8)
        corrupt.append(Data(repeating: 0xAB, count: 4096))
        let pending = StoreImport.pendingFolder(for: current)
        try fm.createDirectory(at: pending, withIntermediateDirectories: true)
        try corrupt.write(to: pending.appending(path: "default.store"))

        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current), .failed(.cannotOpen))
        let reopened = try ModelContainer(for: Schema(FitLogSchema.models), configurations: ModelConfiguration(url: current))
        XCTAssertEqual(try ModelContext(reopened).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertEqual(StoreImport.heldFailure(storeURL: current), .cannotOpen)
    }

    // MARK: - 途中で止まった

    /// 退避の途中で止まった（本体だけ退避した）状態から、次の起動で元に戻す。
    func testRecoversFromInterruptionWhileBackingUp() throws {
        try setUpCurrentAndPending()
        let journal = StoreImport.Journal(phase: .moving, backup: "previous-x", current: ["", "-wal", "-shm"],
                                          incoming: ["", "-wal"])
        let backup = StoreImport.importRoot(for: current).appending(path: "previous-x")
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        try StoreImport.writeJournal(journal, storeURL: current)
        try fm.moveItem(at: file(""), to: backup.appending(path: "default.store"))

        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in XCTFail("開かない") }),
                       .failed(.interrupted))
        assertCurrentRestored()
        assertHeld(.interrupted)
    }

    /// 読み込む本体だけ置いた（-wal はまだ）状態から、次の起動で元に戻す（本体と -wal を混ぜない）。
    func testRecoversFromInterruptionWhilePlacing() throws {
        try setUpCurrentAndPending()
        let journal = StoreImport.Journal(phase: .moving, backup: "previous-x", current: ["", "-wal", "-shm"],
                                          incoming: ["", "-wal"])
        let backup = StoreImport.importRoot(for: current).appending(path: "previous-x")
        let pending = StoreImport.pendingFolder(for: current)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        try StoreImport.writeJournal(journal, storeURL: current)
        for suffix in ["", "-wal", "-shm"] {
            try fm.moveItem(at: file(suffix), to: backup.appending(path: "default.store" + suffix))
        }
        try fm.moveItem(at: pending.appending(path: "default.store"), to: file(""))

        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current), .failed(.interrupted))
        assertCurrentRestored()
        assertHeld(.interrupted)
        XCTAssertFalse(fm.fileExists(atPath: backup.path), "空の退避フォルダが残っている")
    }

    /// 置き終えて開いている途中で止まった（アプリが落ちた）状態からも、元に戻す。
    func testRecoversFromInterruptionWhileOpening() throws {
        try setUpCurrentAndPending()
        let journal = StoreImport.Journal(phase: .placed, backup: "previous-x", current: ["", "-wal", "-shm"],
                                          incoming: ["", "-wal"])
        let backup = StoreImport.importRoot(for: current).appending(path: "previous-x")
        let pending = StoreImport.pendingFolder(for: current)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        try StoreImport.writeJournal(journal, storeURL: current)
        for suffix in ["", "-wal", "-shm"] {
            try fm.moveItem(at: file(suffix), to: backup.appending(path: "default.store" + suffix))
        }
        for suffix in ["", "-wal"] {
            try fm.moveItem(at: pending.appending(path: "default.store" + suffix), to: file(suffix))
        }
        try write("made-by-open", file("-shm"))

        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current), .failed(.interrupted))
        assertCurrentRestored()
        assertHeld(.interrupted)
    }

    /// 元に戻しきれなければ途中経過を残し、次の起動で続きから戻す。
    func testUnfinishedRollbackIsRetriedNextLaunch() throws {
        try setUpCurrentAndPending()
        // 退避3回と置く2回は通し、6回目以降（元に戻す操作）を失敗させる。開けないので元に戻そうとする
        let failing = FailingMoves(failing: 6...1000)
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in throw OpenFailed() }), .recoveryIncomplete)
        XCTAssertNotNil(StoreImport.readJournal(storeURL: current))
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current), .failed(.interrupted))
        assertCurrentRestored()
        assertHeld(.interrupted)
    }

    /// 入れ替えは済んで後片づけの前に止まったときは、元に戻さない。
    func testDoneJournalOnlyCleansUp() throws {
        try write("imported", file(""))
        try fm.createDirectory(at: StoreImport.importRoot(for: current), withIntermediateDirectories: true)
        try StoreImport.writeJournal(StoreImport.Journal(phase: .done, backup: "previous-x", current: [""], incoming: [""]),
                                     storeURL: current)
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .nothing)
        XCTAssertEqual(read(file("")), "imported")
        XCTAssertNil(StoreImport.readJournal(storeURL: current))
    }

    // MARK: - 本人が選んでやり直す・取りやめる

    /// 「もう一度読み込む」で次の起動に入れ替え、済んだら失敗の印は消える。
    func testRetryHeldAppliesOnNextLaunch() throws {
        try setUpCurrentAndPending()
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in throw OpenFailed() }),
                       .failed(.cannotOpen))
        try StoreImport.retryHeld(storeURL: current)
        XCTAssertTrue(StoreImport.hasPending(storeURL: current))
        XCTAssertNil(StoreImport.heldFailure(storeURL: current))
        guard case .applied(let backup) = StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }) else {
            return XCTFail("入れ替わっていない")
        }
        XCTAssertEqual(read(file("")), "imported")
        XCTAssertEqual(read(file("-wal")), "imported-wal")
        XCTAssertFalse(fm.fileExists(atPath: file("-shm").path))
        XCTAssertEqual(read(backup.appending(path: "default.store")), "current")
        XCTAssertFalse(fm.fileExists(atPath: StoreImport.pendingFolder(for: current).appending(path: "reason").path))
        XCTAssertNil(StoreImport.readJournal(storeURL: current))
    }

    /// 「取りやめる」で、入れ替えられなかった記録を消す。今の記録はそのまま。
    func testDiscardHeld() throws {
        try setUpCurrentAndPending()
        _ = StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in throw OpenFailed() })
        try StoreImport.discardHeld(storeURL: current)
        XCTAssertNil(StoreImport.heldFailure(storeURL: current))
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .nothing)
        assertCurrentRestored()
    }

    /// 別の記録を選び直したら、前に入れ替えられなかった記録は使わない。
    func testStagingNewImportClearsHeld() throws {
        try setUpCurrentAndPending()
        _ = StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in throw OpenFailed() })
        try write("second", root.appending(path: "work/original/default.store"))
        let prepared = StoreImport.Prepared(folder: root.appending(path: "work/original"),
                                            preview: StoreImport.Preview(sessions: 1, completedSessions: 1, routines: 0,
                                                                         latestSessionDate: nil, hasWAL: false))
        try StoreImport.stage(prepared, storeURL: current)
        XCTAssertNil(StoreImport.heldFailure(storeURL: current))
        XCTAssertTrue(StoreImport.hasPending(storeURL: current))
    }

    // MARK: - 知らせる文

    func testLaunchNotice() {
        XCTAssertNil(StoreImportSection.launchNotice(.nothing))
        XCTAssertEqual(StoreImportSection.launchNotice(.applied(backup: root))?.title, "記録を読み込みました")
        let failed = StoreImportSection.launchNotice(.failed(.interrupted))
        XCTAssertEqual(failed?.title, "記録を入れ替えられませんでした")
        XCTAssertTrue(failed?.message.contains("今の記録はそのままです") ?? false)
        XCTAssertTrue(failed?.message.contains("もう一度読み込むか") ?? false)
    }

    // MARK: - 元に戻したあとに止まった・書き残せなかった（2026-12-22 レビュー修正）

    private var backupX: URL { StoreImport.importRoot(for: current).appending(path: "previous-x") }
    private var held: URL { StoreImport.heldFolder(for: current) }
    private let fullJournal = StoreImport.Journal(phase: .placed, backup: "previous-x", current: ["", "-wal", "-shm"],
                                                  incoming: ["", "-wal"])

    /// 元に戻して読み込む記録を held へ移した直後、途中経過を消す前に止まっても、元の本体を読み込む記録と取り違えない。
    func testStopAfterMovingToHeldKeepsOriginalInPlace() throws {
        try setUpCurrentAndPending()
        try fm.createDirectory(at: backupX, withIntermediateDirectories: true)
        try StoreImport.writeJournal(fullJournal, storeURL: current)
        try fm.moveItem(at: StoreImport.pendingFolder(for: current), to: held)

        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in XCTFail("開かない") }),
                       .failed(.interrupted))
        assertCurrentRestored()
        assertHeld(.interrupted)
    }

    /// 元に戻し終えた（restored）あとは、ファイルの場所で見分け直さない。その後に開いてできた -wal も残す。
    func testRestoredJournalIsNotReinterpreted() throws {
        try setUpCurrentAndPending()
        var journal = fullJournal
        journal.phase = .restored
        journal.reason = .cannotOpen
        try fm.createDirectory(at: backupX, withIntermediateDirectories: true)
        try StoreImport.writeJournal(journal, storeURL: current)
        // 元に戻したあとで記録を開いて付けた（-wal が書き換わった）
        try write("current-wal-with-new-record", file("-wal"))

        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .failed(.cannotOpen))
        XCTAssertEqual(read(file("")), "current")
        XCTAssertEqual(read(file("-wal")), "current-wal-with-new-record")
        XCTAssertEqual(read(file("-shm")), "current-shm")
        assertHeld(.cannotOpen)
    }

    /// 途中経過を消せないまま何度起動しても、元の記録とその後の記録はそのまま。消せたら終わる。
    func testJournalRemovalFailureIsSafeOnEveryLaunch() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failRemovingJournal = true
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in throw OpenFailed() }), .failed(.cannotOpen))
        XCTAssertEqual(StoreImport.readJournal(storeURL: current)?.phase, .restored)
        assertCurrentRestored()
        // 元の記録を開いて記録を付けた
        try write("current-wal-with-new-record", file("-wal"))
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing, open: { _ in }),
                       .failed(.cannotOpen))
        XCTAssertEqual(read(file("")), "current")
        XCTAssertEqual(read(file("-wal")), "current-wal-with-new-record")
        XCTAssertEqual(read(held.appending(path: "default.store")), "imported")
        XCTAssertFalse(StoreImport.hasPending(storeURL: current))
        // 消せるようになったら終わり、次からは何もしない
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .failed(.cannotOpen))
        XCTAssertNil(StoreImport.readJournal(storeURL: current))
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .nothing)
        XCTAssertEqual(read(file("-wal")), "current-wal-with-new-record")
        XCTAssertEqual(StoreImport.heldFailure(storeURL: current), .cannotOpen)
    }

    /// 元に戻したことを書き残せなければ、通常の記録を開かない（recoveryIncomplete）。次の起動で続きから終える。
    func testRestoredWriteFailureBlocksAndResumesNextLaunch() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failJournalPhases = ["restored"]
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in throw OpenFailed() }), .recoveryIncomplete)
        XCTAssertEqual(StoreImport.readJournal(storeURL: current)?.phase, .placed)
        assertCurrentRestored()
        XCTAssertTrue(fm.fileExists(atPath: StoreImport.pendingFolder(for: current).appending(path: "default.store").path))

        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in XCTFail("開かない") }),
                       .failed(.interrupted))
        assertCurrentRestored()
        assertHeld(.interrupted)
    }

    /// 二重の失敗（開けない・戻したことも書けない・途中経過も消せない）のあとも、次の起動で元の記録に戻る。
    func testDoubleFailureThenLaterLaunchRestores() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failJournalPhases = ["restored", "done"]
        failing.failRemovingJournal = true
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in throw OpenFailed() }), .recoveryIncomplete)
        // 次の起動でも同じく書けない
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in XCTFail("開かない") }), .recoveryIncomplete)
        assertCurrentRestored()
        // 書けるようになった起動で終わる
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in XCTFail("開かない") }),
                       .failed(.interrupted))
        assertCurrentRestored()
        assertHeld(.interrupted)
    }

    /// 済んだこと（done）を書けなくても、途中経過を消せれば入れ替えは済む。
    func testDoneWriteFailureWithRemovableJournalApplies() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failJournalPhases = ["done"]
        guard case .applied = StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing, open: { _ in }) else {
            return XCTFail("入れ替わっていない")
        }
        XCTAssertEqual(read(file("")), "imported")
        XCTAssertNil(StoreImport.readJournal(storeURL: current))
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .nothing)
        XCTAssertEqual(read(file("")), "imported")
    }

    /// done を書けず途中経過も消せなければ、取り違えないよう元の記録に戻す。
    func testDoneWriteAndRemovalFailureRollsBack() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failJournalPhases = ["done"]
        failing.failRemovingJournal = true
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing, open: { _ in }),
                       .failed(.cannotRecord))
        assertCurrentRestored()
        XCTAssertEqual(StoreImport.readJournal(storeURL: current)?.phase, .restored)
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .failed(.cannotRecord))
        assertCurrentRestored()
        assertHeld(.cannotRecord)
    }

    /// 最初の途中経過を書けなければ、何も動かさずに読み込みを止める（自動ではやり直さない）。
    func testFirstJournalWriteFailureMovesNothing() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failJournalPhases = ["moving"]
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing, open: { _ in }),
                       .failed(.cannotRecord))
        XCTAssertEqual(failing.moves, 1, "held へ移す1回だけ")
        assertCurrentRestored()
        assertHeld(.cannotRecord)
    }

    /// 途中経過が読めなければ、ファイルに触らず通常の記録も開かない。
    func testUnreadableJournalBlocksWithoutTouchingFiles() throws {
        try setUpCurrentAndPending()
        try write("{broken", StoreImport.journalURL(for: current))
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in XCTFail("開かない") }),
                       .recoveryIncomplete)
        assertCurrentRestored()
        XCTAssertTrue(StoreImport.hasPending(storeURL: current))
        XCTAssertEqual(StoreRecoveryView.status(after: StoreImport.recoverIfNeeded(storeURL: current)), .stillBlocked)
        XCTAssertNil(StoreImportSection.launchNotice(.recoveryIncomplete))
    }

    /// 復旧の画面の「もう一度復旧する」は、止まったところから続けて終える。
    func testRecoveryViewRetryResumes() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failJournalPhases = ["restored"]
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in throw OpenFailed() }), .recoveryIncomplete)
        XCTAssertEqual(StoreRecoveryView.status(after: StoreImport.recoverIfNeeded(storeURL: current)), .recovered)
        assertCurrentRestored()
        assertHeld(.interrupted)
        XCTAssertEqual(StoreRecoveryView.status(after: nil), .recovered)
    }

    /// 本物のストア（-wal あり）で、戻したことを書けなくても元の記録と -wal を保ち、次の起動で開ける。
    func testRealStoreWithWALSurvivesDoubleFailure() throws {
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        // 作ったストアを閉じてから中身を控える（閉じる前に控えると、閉じたときの書き込みで変わる）
        try autoreleasepool {
            let container = try ModelContainer(for: Schema(FitLogSchema.models), configurations: ModelConfiguration(url: current))
            let context = ModelContext(container)
            for day in 0..<3 {
                context.insert(WorkoutSession(date: Date(timeIntervalSince1970: 1_765_000_000 + Double(day) * 86_400),
                                              status: .completed))
            }
            try context.save()
        }
        let before = StoreImport.suffixes.map { (try? Data(contentsOf: file($0))) }
        let pending = StoreImport.pendingFolder(for: current)
        try write("imported", pending.appending(path: "default.store"))
        let failing = FailingMoves()
        failing.failJournalPhases = ["restored"]
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in throw OpenFailed() }), .recoveryIncomplete)
        XCTAssertEqual(StoreImport.suffixes.map { (try? Data(contentsOf: file($0))) }, before, "元の記録と -wal が変わった")
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current), .failed(.interrupted))
        XCTAssertEqual(StoreImport.suffixes.map { (try? Data(contentsOf: file($0))) }, before)
        let reopened = try ModelContainer(for: Schema(FitLogSchema.models), configurations: ModelConfiguration(url: current))
        XCTAssertEqual(try ModelContext(reopened).fetchCount(FetchDescriptor<WorkoutSession>()), 3)
    }

    // MARK: - 保留にできない・前回の後片づけが残っている（2026-12-22 再レビュー修正）

    private func preparedSecond() throws -> StoreImport.Prepared {
        let folder = root.appending(path: "work-\(UUID().uuidString)/original")
        try write("second", folder.appending(path: "default.store"))
        return StoreImport.Prepared(folder: folder,
                                    preview: StoreImport.Preview(sessions: 1, completedSessions: 1, routines: 0,
                                                                 latestSessionDate: nil, hasWAL: false))
    }

    /// 最初の途中経過も書けず held へも移せなければ、通常の記録を開かない（holdIncomplete）。何も動かさない。
    func testHoldFailureBlocksWithoutTouchingRecords() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves(failing: 1...1)
        failing.failJournalPhases = ["moving"]
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in XCTFail("開かない") }), .holdIncomplete)
        assertCurrentRestored()
        XCTAssertTrue(StoreImport.hasPending(storeURL: current))
        XCTAssertNil(StoreImport.readJournal(storeURL: current))
        XCTAssertNil(StoreImportSection.launchNotice(.holdIncomplete))
        XCTAssertEqual(StoreRecoveryView.status(after: .holdIncomplete), .stillBlocked)
    }

    /// 「もう一度試す」がまだ移せなければ止めたまま。移せたら保留になり、次の起動では入れ替えない。
    func testResumeBlockedHoldsPendingThenNextLaunchDoesNothing() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves(failing: 1...1000)
        failing.failJournalPhases = ["moving"]
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing, open: { _ in }),
                       .holdIncomplete)
        XCTAssertEqual(StoreImport.resumeBlocked(storeURL: current, fileManager: failing), .holdIncomplete)
        XCTAssertEqual(StoreImport.resumeBlocked(storeURL: current), .failed(.cannotRecord))
        XCTAssertEqual(StoreRecoveryView.status(after: .failed(.cannotRecord)), .recovered)
        assertHeld(.cannotRecord)
        // 次の起動（記録を開く）では入れ替えない
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .nothing)
        assertCurrentRestored()
        XCTAssertNil(StoreImport.resumeBlocked(storeURL: current))
    }

    /// 保留にせず開き直したときは、記録を開いていないので、準備した読み込みをそのまま試してよい（元の記録は退避される）。
    func testHoldFailureThenRestartRetriesApplySafely() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves(failing: 1...1)
        failing.failJournalPhases = ["moving"]
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing, open: { _ in }),
                       .holdIncomplete)
        guard case .applied(let backup) = StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }) else {
            return XCTFail("入れ替わっていない")
        }
        XCTAssertEqual(read(file("")), "imported")
        XCTAssertEqual(read(backup.appending(path: "default.store")), "current")
        XCTAssertEqual(read(backup.appending(path: "default.store-wal")), "current-wal")
    }

    /// 前回の done が消せずに残っていても、新しい準備の前に後片づけを済ませ、次の起動で新しい準備を入れ替える。
    func testStaleDoneJournalIsSettledBeforeStage() throws {
        try write("imported", file(""))
        try fm.createDirectory(at: StoreImport.importRoot(for: current), withIntermediateDirectories: true)
        try StoreImport.writeJournal(StoreImport.Journal(phase: .done, backup: "previous-x", current: [""], incoming: [""]),
                                     storeURL: current)
        try StoreImport.stage(try preparedSecond(), storeURL: current)
        XCTAssertNil(StoreImport.readJournal(storeURL: current))
        XCTAssertTrue(StoreImport.hasPending(storeURL: current))
        guard case .applied = StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }) else {
            return XCTFail("新しい準備が入れ替わっていない")
        }
        XCTAssertEqual(read(file("")), "second")
    }

    /// 前回の restored が消せないうちは新しい準備を受け付けない。開き直して片づいたあとの準備は、前回の処理に消されない。
    func testUnremovableRestoredJournalRejectsStageUntilSettled() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failRemovingJournal = true
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in throw OpenFailed() }), .failed(.cannotOpen))
        XCTAssertEqual(StoreImport.readJournal(storeURL: current)?.phase, .restored)

        XCTAssertThrowsError(try StoreImport.stage(try preparedSecond(), storeURL: current, fileManager: failing)) {
            XCTAssertEqual($0 as? StoreImport.Failure, .previousRunNotSettled)
        }
        XCTAssertFalse(StoreImport.hasPending(storeURL: current), "受け付けなかった準備が置かれている")
        XCTAssertEqual(StoreImportSection.stageErrorMessage(StoreImport.Failure.previousRunNotSettled),
                       StoreImportSection.message(for: .previousRunNotSettled))

        // 開き直すと前回の後片づけが終わる
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .failed(.cannotOpen))
        XCTAssertNil(StoreImport.readJournal(storeURL: current))
        // そのあとの準備は、次の起動で前回の処理に消されず入れ替わる
        try StoreImport.stage(try preparedSecond(), storeURL: current)
        guard case .applied = StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }) else {
            return XCTFail("新しい準備が入れ替わっていない")
        }
        XCTAssertEqual(read(file("")), "second")
        XCTAssertNil(StoreImport.heldFailure(storeURL: current))
    }

    /// 前回の restored が消せないうちは「もう一度読み込む」も受け付けない。片づいたあとは次の起動で入れ替わる。
    func testUnremovableRestoredJournalRejectsRetryHeldUntilSettled() throws {
        try setUpCurrentAndPending()
        let failing = FailingMoves()
        failing.failRemovingJournal = true
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, fileManager: failing,
                                                        open: { _ in throw OpenFailed() }), .failed(.cannotOpen))
        XCTAssertThrowsError(try StoreImport.retryHeld(storeURL: current, fileManager: failing)) {
            XCTAssertEqual($0 as? StoreImport.Failure, .previousRunNotSettled)
        }
        XCTAssertFalse(StoreImport.hasPending(storeURL: current))
        XCTAssertEqual(read(held.appending(path: "default.store")), "imported")

        // 後片づけを済ませられれば、その場でやり直せる
        try StoreImport.retryHeld(storeURL: current)
        XCTAssertNil(StoreImport.readJournal(storeURL: current))
        XCTAssertTrue(StoreImport.hasPending(storeURL: current))
        guard case .applied = StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }) else {
            return XCTFail("やり直した準備が入れ替わっていない")
        }
        XCTAssertEqual(read(file("")), "imported")
        XCTAssertEqual(read(file("-wal")), "imported-wal")
    }

    /// 途中経過が読めないときも、新しい準備を受け付けない。
    func testUnreadableJournalRejectsStage() throws {
        try write("current", file(""))
        try write("{broken", StoreImport.journalURL(for: current))
        XCTAssertThrowsError(try StoreImport.stage(try preparedSecond(), storeURL: current)) {
            XCTAssertEqual($0 as? StoreImport.Failure, .previousRunNotSettled)
        }
        XCTAssertFalse(StoreImport.hasPending(storeURL: current))
    }
}