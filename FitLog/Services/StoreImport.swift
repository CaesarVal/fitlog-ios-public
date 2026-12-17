import Foundation
import SwiftData

/// アプリが使うモデルの一覧（ModelContainer と、記録の読み込みの確認で共通に使う）。
/// Models.swift のモデルを足したら、ここにも足す。
enum FitLogSchema {
    static let models: [any PersistentModel.Type] = [
        Exercise.self,
        WorkoutSession.self,
        WorkoutExercise.self,
        WorkoutSet.self,
        Routine.self,
        RoutineExercise.self,
        UserProfile.self,
        GoalSettings.self,
        BodyPartRestSetting.self,
        DashboardCardSetting.self,
        NotificationSetting.self,
        DayPhase.self,
    ]

    /// 記録の保存先（ModelContainer の既定。Application Support の default.store）。
    static var storeURL: URL { URL.applicationSupportDirectory.appending(path: "default.store") }
}

/// バックアップの default.store から記録を読み込む（2026-12-17 本人決定）。
///
/// SwiftData は起動時にストアを開くので、開いている間は置き換えない。次の3段階で行う。
/// 1. 選んだファイル（default.store と、あれば -wal・-shm）を一時フォルダへ写し、別の写しを開いて中身を確かめる（prepare）
/// 2. 確かめた元の写しを「次の起動で入れ替える」場所へ置く（stage）
/// 3. 次の起動で ModelContainer を作る前に、今のストアを退避フォルダへ移して入れ替える（applyPendingIfNeeded）
///
/// 今の記録は消さずに退避フォルダ（Application Support/FitLogImport/previous-日時）へ残す。
/// -wal・-shm は本体と組で動かす（古い -wal が新しい本体に当たって壊れないように、今の3つはまとめて退避する）。
enum StoreImport {
    static let suffixes = ["", "-wal", "-shm"]

    enum Failure: Error, Equatable {
        /// 本体（default.store など、-wal・-shm 以外）が選ばれていない
        case noStoreFile
        /// 本体らしいファイルが2つ以上ある
        case multipleStoreFiles
        /// SQLite のファイルではない
        case notSQLite
        /// FIT LOG の記録として開けない（モデルが合わないなど）
        case cannotOpen
        /// トレーニング記録もルーティンも入っていない（空で上書きしない）
        case empty
        /// ファイルを写せなかった（iCloud から取り込み中など）
        case cannotCopy
    }

    /// 選んだファイルの組。
    struct Picked: Equatable {
        let store: URL
        let wal: URL?
        let shm: URL?
    }

    /// 中身の確認結果（読み込む前に本人に見せる）。
    struct Preview: Equatable {
        let sessions: Int
        let completedSessions: Int
        let routines: Int
        let latestSessionDate: Date?
        /// -wal を一緒に選んだか（選んでいなければ、最後の記録が欠けているかもしれないと伝える）
        let hasWAL: Bool
    }

    /// 確認まで済んだ読み込み（一時フォルダの元の写しと、その中身）。
    struct Prepared: Equatable {
        let folder: URL
        let preview: Preview
    }

    /// 選んだファイルを本体と -wal・-shm に分ける。
    static func classify(_ urls: [URL]) throws -> Picked {
        let stores = urls.filter { url in !suffixes.dropFirst().contains { url.lastPathComponent.hasSuffix($0) } }
        guard let store = stores.first else { throw Failure.noStoreFile }
        guard stores.count == 1 else { throw Failure.multipleStoreFiles }
        let name = store.lastPathComponent
        return Picked(store: store,
                      wal: urls.first { $0.lastPathComponent == name + "-wal" },
                      shm: urls.first { $0.lastPathComponent == name + "-shm" })
    }

    /// SQLite のファイルか（先頭16バイトで見る）。
    static func isSQLite(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 16) else { return false }
        return head == Data("SQLite format 3\u{0}".utf8)
    }

    /// 本体と -wal・-shm を、folder に name・name-wal・name-shm として写す。
    static func copy(_ picked: Picked, to folder: URL, name: String = "default.store",
                     fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let pairs: [(URL?, String)] = [(picked.store, ""), (picked.wal, "-wal"), (picked.shm, "-shm")]
        for case let (source?, suffix) in pairs {
            let target = folder.appending(path: name + suffix)
            if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
            try fileManager.copyItem(at: source, to: target)
        }
    }

    /// ストアを開いて中身を数える。開けない・空なら投げる。開くのは写しだけにする（元のファイルは開かない）。
    static func inspect(storeAt url: URL, hasWAL: Bool) throws -> Preview {
        guard isSQLite(url) else { throw Failure.notSQLite }
        let preview: Preview
        do {
            let container = try ModelContainer(for: Schema(FitLogSchema.models),
                                               configurations: ModelConfiguration(url: url))
            let context = ModelContext(container)
            let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
            let routines = try context.fetchCount(FetchDescriptor<Routine>())
            preview = Preview(sessions: sessions.count,
                              completedSessions: sessions.filter { $0.status == .completed }.count,
                              routines: routines,
                              latestSessionDate: sessions.map(\.date).max(),
                              hasWAL: hasWAL)
        } catch {
            throw Failure.cannotOpen
        }
        guard preview.sessions > 0 || preview.routines > 0 else { throw Failure.empty }
        return preview
    }

    /// 選んだファイルを一時フォルダへ写して確かめる。確かめ用の写しは捨て、元の写しを返す。
    static func prepare(_ urls: [URL], workRoot: URL = FileManager.default.temporaryDirectory,
                        fileManager: FileManager = .default) throws -> Prepared {
        let picked = try classify(urls)
        let work = workRoot.appending(path: "FitLogImport-\(UUID().uuidString)")
        let original = work.appending(path: "original")
        let check = work.appending(path: "check")
        do {
            try copy(picked, to: original, fileManager: fileManager)
            try copy(picked, to: check, fileManager: fileManager)
        } catch {
            try? fileManager.removeItem(at: work)
            throw Failure.cannotCopy
        }
        do {
            let preview = try inspect(storeAt: check.appending(path: "default.store"), hasWAL: picked.wal != nil)
            try? fileManager.removeItem(at: check)
            return Prepared(folder: original, preview: preview)
        } catch {
            try? fileManager.removeItem(at: work)
            throw error
        }
    }

    // MARK: - 次の起動で入れ替える

    /// 入れ替え用のフォルダ（ストアと同じ場所の FitLogImport）。
    static func importRoot(for storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent().appending(path: "FitLogImport")
    }

    static func pendingFolder(for storeURL: URL) -> URL {
        importRoot(for: storeURL).appending(path: "pending")
    }

    /// 次の起動で入れ替える準備があるか。
    static func hasPending(storeURL: URL = FitLogSchema.storeURL, fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: pendingFolder(for: storeURL).appending(path: storeURL.lastPathComponent).path)
    }

    /// 確かめた写しを、次の起動で入れ替える場所へ置く。前の準備があれば置き換える。
    static func stage(_ prepared: Prepared, storeURL: URL = FitLogSchema.storeURL,
                      fileManager: FileManager = .default) throws {
        let root = importRoot(for: storeURL)
        let pending = pendingFolder(for: storeURL)
        let incoming = root.appending(path: "pending-incoming")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: incoming.path) { try fileManager.removeItem(at: incoming) }
        try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
        let name = storeURL.lastPathComponent
        for suffix in suffixes {
            let source = prepared.folder.appending(path: "default.store" + suffix)
            if fileManager.fileExists(atPath: source.path) {
                try fileManager.copyItem(at: source, to: incoming.appending(path: name + suffix))
            }
        }
        // 全部そろってから入れ替える（途中で止まっても、半端な準備を残さない）
        if fileManager.fileExists(atPath: pending.path) { try fileManager.removeItem(at: pending) }
        try fileManager.moveItem(at: incoming, to: pending)
        try? fileManager.removeItem(at: prepared.folder.deletingLastPathComponent())
    }

    /// 準備を取り消す（次の起動で入れ替えない）。
    static func cancelPending(storeURL: URL = FitLogSchema.storeURL, fileManager: FileManager = .default) throws {
        let pending = pendingFolder(for: storeURL)
        if fileManager.fileExists(atPath: pending.path) { try fileManager.removeItem(at: pending) }
    }

    enum ApplyResult: Equatable {
        case nothing
        /// 入れ替えた。前の記録は backup に退避した
        case applied(backup: URL)
        /// 入れ替えられなかった。今の記録はそのまま（準備は残す）
        case failed
    }

    /// 次の起動で入れ替える準備があれば、ModelContainer を作る前に入れ替える。
    /// 今の本体・-wal・-shm をまとめて退避フォルダへ移し、準備したものを置く。途中で失敗したら元に戻す。
    @discardableResult
    static func applyPendingIfNeeded(storeURL: URL = FitLogSchema.storeURL, now: Date = Date(),
                                     fileManager: FileManager = .default) -> ApplyResult {
        guard hasPending(storeURL: storeURL, fileManager: fileManager) else { return .nothing }
        let base = storeURL.deletingLastPathComponent()
        let name = storeURL.lastPathComponent
        let pending = pendingFolder(for: storeURL)
        let stamp = Self.stamp(now)
        let backup = importRoot(for: storeURL).appending(path: "previous-\(stamp)")
        var movedOut: [String] = []
        var movedIn: [String] = []
        do {
            try fileManager.createDirectory(at: backup, withIntermediateDirectories: true)
            for suffix in suffixes where fileManager.fileExists(atPath: base.appending(path: name + suffix).path) {
                try fileManager.moveItem(at: base.appending(path: name + suffix), to: backup.appending(path: name + suffix))
                movedOut.append(suffix)
            }
            for suffix in suffixes where fileManager.fileExists(atPath: pending.appending(path: name + suffix).path) {
                try fileManager.moveItem(at: pending.appending(path: name + suffix), to: base.appending(path: name + suffix))
                movedIn.append(suffix)
            }
            try? fileManager.removeItem(at: pending)
            return .applied(backup: backup)
        } catch {
            // 置いた分を準備へ戻し、退避した分を元の場所へ戻す
            for suffix in movedIn {
                try? fileManager.moveItem(at: base.appending(path: name + suffix), to: pending.appending(path: name + suffix))
            }
            for suffix in movedOut {
                try? fileManager.moveItem(at: backup.appending(path: name + suffix), to: base.appending(path: name + suffix))
            }
            return .failed
        }
    }

    /// 退避フォルダ名に使う日時（例: 20261217-153000）。
    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
