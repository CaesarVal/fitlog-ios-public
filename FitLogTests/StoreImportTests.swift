import XCTest
import SwiftData
@testable import FitLog

/// 記録の読み込み（バックアップの default.store から。2026-12-17）をテストする。
/// 選んだファイルの見分け、中身の確認（空や別物では入れ替えない）、次の起動での入れ替えと退避。
final class StoreImportTests: XCTestCase {

    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appending(path: "StoreImportTests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    private func write(_ text: String, _ path: String) throws -> URL {
        let url = root.appending(path: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func read(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// 本物の FIT LOG のストアを作る（sessions 件のトレーニング記録）。
    private func makeStore(in folder: String, sessions: Int, routines: Int = 0) throws -> URL {
        let dir = root.appending(path: folder)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "default.store")
        do {
            let container = try ModelContainer(for: Schema(FitLogSchema.models), configurations: ModelConfiguration(url: url))
            let context = ModelContext(container)
            for index in 0..<sessions {
                let session = WorkoutSession(date: Date(timeIntervalSince1970: 1_765_000_000 + Double(index) * 86_400),
                                             status: index == 0 ? .planned : .completed)
                context.insert(session)
            }
            for index in 0..<routines {
                context.insert(Routine(name: "ルーティン\(index)", order: index))
            }
            try context.save()
        }
        return url
    }

    // MARK: - 選んだファイルの見分け

    func testClassifyFindsStoreAndSidecars() throws {
        let store = root.appending(path: "default.store")
        let wal = root.appending(path: "default.store-wal")
        let shm = root.appending(path: "default.store-shm")
        let picked = try StoreImport.classify([wal, store, shm])
        XCTAssertEqual(picked, StoreImport.Picked(store: store, wal: wal, shm: shm))
        XCTAssertEqual(try StoreImport.classify([store]), StoreImport.Picked(store: store, wal: nil, shm: nil))
    }

    func testClassifyRejectsMissingOrMultipleStores() {
        XCTAssertThrowsError(try StoreImport.classify([root.appending(path: "default.store-wal")])) {
            XCTAssertEqual($0 as? StoreImport.Failure, .noStoreFile)
        }
        XCTAssertThrowsError(try StoreImport.classify([root.appending(path: "a.store"), root.appending(path: "b.store")])) {
            XCTAssertEqual($0 as? StoreImport.Failure, .multipleStoreFiles)
        }
    }

    // MARK: - 中身の確認

    /// 本物のストアなら件数と最新の日付を返す。
    func testPrepareReadsRealStore() throws {
        let store = try makeStore(in: "backup", sessions: 3, routines: 1)
        let siblings = StoreImport.suffixes.map { store.deletingLastPathComponent().appending(path: "default.store" + $0) }
            .filter { fm.fileExists(atPath: $0.path) }
        let prepared = try StoreImport.prepare(siblings, workRoot: root.appending(path: "work"))
        XCTAssertEqual(prepared.preview.sessions, 3)
        XCTAssertEqual(prepared.preview.completedSessions, 2)
        XCTAssertEqual(prepared.preview.routines, 1)
        XCTAssertEqual(prepared.preview.latestSessionDate, Date(timeIntervalSince1970: 1_765_000_000 + 2 * 86_400))
        XCTAssertTrue(fm.fileExists(atPath: prepared.folder.appending(path: "default.store").path))
    }

    /// SQLite でないファイル・空の記録は読み込まない。
    func testPrepareRejectsNonSQLiteAndEmptyStore() throws {
        let text = try write("hello", "x/default.store")
        XCTAssertThrowsError(try StoreImport.prepare([text], workRoot: root.appending(path: "work"))) {
            XCTAssertEqual($0 as? StoreImport.Failure, .notSQLite)
        }
        let empty = try makeStore(in: "empty", sessions: 0)
        XCTAssertThrowsError(try StoreImport.prepare([empty], workRoot: root.appending(path: "work"))) {
            XCTAssertEqual($0 as? StoreImport.Failure, .empty)
        }
    }

    // MARK: - 次の起動で入れ替える

    /// 準備がなければ何もしない。
    func testApplyWithoutPendingDoesNothing() throws {
        let current = try write("current", "app/default.store")
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current), .nothing)
        XCTAssertEqual(read(current), "current")
    }

    /// 準備があれば、今の本体・-wal・-shm をまとめて退避し、準備したものに入れ替える。
    /// 準備に -wal がなければ、今の -wal は残さない（古い -wal が新しい本体に当たらない）。
    func testApplySwapsAndBacksUpAllFiles() throws {
        let current = try write("current", "app/default.store")
        _ = try write("current-wal", "app/default.store-wal")
        _ = try write("current-shm", "app/default.store-shm")
        let prepared = StoreImport.Prepared(folder: root.appending(path: "work/original"),
                                            preview: StoreImport.Preview(sessions: 1, completedSessions: 1, routines: 0,
                                                                         latestSessionDate: nil, hasWAL: false))
        _ = try write("imported", "work/original/default.store")
        try StoreImport.stage(prepared, storeURL: current)
        XCTAssertTrue(StoreImport.hasPending(storeURL: current))
        // 準備しただけでは今の記録は変わらない
        XCTAssertEqual(read(current), "current")

        let now = Date(timeIntervalSince1970: 1_766_000_000)
        guard case .applied(let backup) = StoreImport.applyPendingIfNeeded(storeURL: current, now: now, open: { _ in }) else {
            return XCTFail("入れ替わっていない")
        }
        XCTAssertEqual(read(current), "imported")
        XCTAssertFalse(fm.fileExists(atPath: current.path + "-wal"))
        XCTAssertFalse(fm.fileExists(atPath: current.path + "-shm"))
        XCTAssertEqual(read(backup.appending(path: "default.store")), "current")
        XCTAssertEqual(read(backup.appending(path: "default.store-wal")), "current-wal")
        XCTAssertEqual(read(backup.appending(path: "default.store-shm")), "current-shm")
        XCTAssertFalse(StoreImport.hasPending(storeURL: current))
        // 2回目の起動では何もしない
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current, open: { _ in }), .nothing)
    }

    /// 準備を取り消せば、次の起動で入れ替えない。
    func testCancelPending() throws {
        let current = try write("current", "app/default.store")
        _ = try write("imported", "work/original/default.store")
        let prepared = StoreImport.Prepared(folder: root.appending(path: "work/original"),
                                            preview: StoreImport.Preview(sessions: 1, completedSessions: 0, routines: 0,
                                                                         latestSessionDate: nil, hasWAL: false))
        try StoreImport.stage(prepared, storeURL: current)
        try StoreImport.cancelPending(storeURL: current)
        XCTAssertEqual(StoreImport.applyPendingIfNeeded(storeURL: current), .nothing)
        XCTAssertEqual(read(current), "current")
    }

    /// 本物のストアで、準備 → 入れ替え → 開くと、読み込んだ記録が見える。
    func testEndToEndWithRealStores() throws {
        let current = try makeStore(in: "app", sessions: 1)
        let backupStore = try makeStore(in: "backup", sessions: 4)
        let files = StoreImport.suffixes.map { backupStore.deletingLastPathComponent().appending(path: "default.store" + $0) }
            .filter { fm.fileExists(atPath: $0.path) }
        let prepared = try StoreImport.prepare(files, workRoot: root.appending(path: "work"))
        try StoreImport.stage(prepared, storeURL: current)
        guard case .applied = StoreImport.applyPendingIfNeeded(storeURL: current) else { return XCTFail("入れ替わっていない") }

        let container = try ModelContainer(for: Schema(FitLogSchema.models), configurations: ModelConfiguration(url: current))
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutSession>()), 4)
    }
}
