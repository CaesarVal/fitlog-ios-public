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
/// 3. 次の起動で ModelContainer を作る前に、今のストアを退避フォルダへ移して入れ替え、開けるか確かめる（applyPendingIfNeeded）
///
/// 今の記録は消さずに退避フォルダ（Application Support/FitLogImport/previous-日時）へ残す。
/// -wal・-shm は本体と組で動かす（古い -wal が新しい本体に当たって壊れないように、今の3つはまとめて退避する）。
/// 入れ替えの途中経過を書いておき、途中で止まったら次の起動で元に戻す。開けない・移せないときも元に戻し、
/// 読み込む記録は held に残して本人に知らせる（自動ではやり直さない。2026-12-18 レビュー修正）。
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

    /// 入れ替えられなかった記録の置き場所（自動では入れ替えない。本人が「もう一度」か「取りやめる」を選ぶ）。
    static func heldFolder(for storeURL: URL) -> URL {
        importRoot(for: storeURL).appending(path: "held")
    }

    /// 入れ替えの途中経過（途中で止まったら、次の起動でこれを見て元に戻す）。
    static func journalURL(for storeURL: URL) -> URL {
        importRoot(for: storeURL).appending(path: "apply-journal.json")
    }

    /// 次の起動で入れ替える準備があるか。
    static func hasPending(storeURL: URL = FitLogSchema.storeURL, fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: pendingFolder(for: storeURL).appending(path: storeURL.lastPathComponent).path)
    }

    /// 確かめた写しを、次の起動で入れ替える場所へ置く。前の準備や、入れ替えられなかった記録があれば置き換える。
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
        // 新しく選び直したので、前に入れ替えられなかった記録は使わない
        try? fileManager.removeItem(at: heldFolder(for: storeURL))
        try? fileManager.removeItem(at: prepared.folder.deletingLastPathComponent())
    }

    /// 準備を取り消す（次の起動で入れ替えない）。
    static func cancelPending(storeURL: URL = FitLogSchema.storeURL, fileManager: FileManager = .default) throws {
        let pending = pendingFolder(for: storeURL)
        if fileManager.fileExists(atPath: pending.path) { try fileManager.removeItem(at: pending) }
    }

    /// 入れ替えられなかった理由。
    enum ApplyFailure: String, Codable, Equatable {
        /// ファイルを移せなかった
        case cannotMove
        /// 入れ替えた記録を開けなかった
        case cannotOpen
        /// 前回の入れ替えが途中で止まっていた（アプリが落ちた・終了したなど）
        case interrupted
    }

    enum ApplyResult: Equatable {
        case nothing
        /// 入れ替えた。前の記録は backup に退避した
        case applied(backup: URL)
        /// 入れ替えられず、元の記録に戻した。読み込む記録は held に残し、自動ではやり直さない
        case failed(ApplyFailure)
    }

    /// 入れ替えの途中経過。動かす前に書き、動かし終えたら書き換える。
    struct Journal: Codable, Equatable {
        enum Phase: String, Codable {
            /// ファイルを動かしている途中
            case moving
            /// 置き終えて、開けるか確かめている途中
            case placed
            /// 入れ替えが済んだ（後片づけだけ残っている）
            case done
        }

        var phase: Phase
        /// 退避フォルダの名前（FitLogImport の中）
        var backup: String
        /// 入れ替える前にあった今の記録のファイル（"" = 本体、"-wal"、"-shm"）
        var current: [String]
        /// 置く記録のファイル
        var incoming: [String]
    }

    static func readJournal(storeURL: URL) -> Journal? {
        guard let data = try? Data(contentsOf: journalURL(for: storeURL)) else { return nil }
        return try? JSONDecoder().decode(Journal.self, from: data)
    }

    static func writeJournal(_ journal: Journal, storeURL: URL) throws {
        try JSONEncoder().encode(journal).write(to: journalURL(for: storeURL), options: .atomic)
    }

    /// 次の起動で入れ替える準備があれば、ModelContainer を作る前に入れ替える。
    /// 1. 前回の入れ替えが途中で止まっていたら、元の記録に戻す（読み込む記録は held に残す）
    /// 2. 今の本体・-wal・-shm をまとめて退避フォルダへ移し、準備したものを置く
    /// 3. 置いた記録を開いて確かめる。開けなければ元の記録に戻す
    /// 失敗したら準備は held へ移し、次の起動で自動ではやり直さない（その間に付けた記録を隠さないため）。
    @discardableResult
    static func applyPendingIfNeeded(storeURL: URL = FitLogSchema.storeURL, now: Date = Date(),
                                     fileManager: FileManager = .default,
                                     open: (URL) throws -> Void = verifyOpens) -> ApplyResult {
        if let journal = readJournal(storeURL: storeURL) {
            if journal.phase == .done {
                finish(storeURL: storeURL, fileManager: fileManager)
                return .nothing
            }
            rollBack(journal, reason: .interrupted, storeURL: storeURL, fileManager: fileManager)
            return .failed(.interrupted)
        }
        guard hasPending(storeURL: storeURL, fileManager: fileManager) else { return .nothing }
        let base = storeURL.deletingLastPathComponent()
        let name = storeURL.lastPathComponent
        let pending = pendingFolder(for: storeURL)
        let backupName = "previous-\(Self.stamp(now))"
        let backup = importRoot(for: storeURL).appending(path: backupName)
        var journal = Journal(
            phase: .moving, backup: backupName,
            current: suffixes.filter { fileManager.fileExists(atPath: base.appending(path: name + $0).path) },
            incoming: suffixes.filter { fileManager.fileExists(atPath: pending.appending(path: name + $0).path) })
        do {
            try fileManager.createDirectory(at: backup, withIntermediateDirectories: true)
            try writeJournal(journal, storeURL: storeURL)
            for suffix in journal.current {
                try fileManager.moveItem(at: base.appending(path: name + suffix), to: backup.appending(path: name + suffix))
            }
            for suffix in journal.incoming {
                try fileManager.moveItem(at: pending.appending(path: name + suffix), to: base.appending(path: name + suffix))
            }
            journal.phase = .placed
            try writeJournal(journal, storeURL: storeURL)
        } catch {
            rollBack(journal, reason: .cannotMove, storeURL: storeURL, fileManager: fileManager)
            return .failed(.cannotMove)
        }
        do {
            try open(storeURL)
        } catch {
            rollBack(journal, reason: .cannotOpen, storeURL: storeURL, fileManager: fileManager)
            return .failed(.cannotOpen)
        }
        journal.phase = .done
        try? writeJournal(journal, storeURL: storeURL)
        finish(storeURL: storeURL, fileManager: fileManager)
        return .applied(backup: backup)
    }

    /// 置いた記録が FIT LOG の記録として開けるか（開けなければ投げる）。
    static func verifyOpens(_ url: URL) throws {
        let container = try ModelContainer(for: Schema(FitLogSchema.models),
                                           configurations: ModelConfiguration(url: url))
        _ = try ModelContext(container).fetchCount(FetchDescriptor<WorkoutSession>())
    }

    /// 入れ替えが済んだあとの後片づけ。
    private static func finish(storeURL: URL, fileManager: FileManager) {
        try? fileManager.removeItem(at: pendingFolder(for: storeURL))
        try? fileManager.removeItem(at: heldFolder(for: storeURL))
        try? fileManager.removeItem(at: journalURL(for: storeURL))
    }

    /// 元の記録に戻す。どこまで動かしたかは、ファイルのある場所で見分ける。
    /// - 置いた記録（本体の場所にあり、準備にないもの）は準備へ戻す
    /// - 開いたときにできた -wal・-shm など、元の記録でないものは退避フォルダの discarded へよける（消さない）
    /// - 退避した元の記録を本体の場所へ戻す
    /// 全部戻せたら、準備を held へ移して途中経過を消す。戻しきれなければ途中経過を残し、次の起動でやり直す。
    @discardableResult
    static func rollBack(_ journal: Journal, reason: ApplyFailure, storeURL: URL,
                         fileManager: FileManager = .default) -> Bool {
        let base = storeURL.deletingLastPathComponent()
        let name = storeURL.lastPathComponent
        let root = importRoot(for: storeURL)
        let pending = pendingFolder(for: storeURL)
        let backup = root.appending(path: journal.backup)
        func exists(_ url: URL) -> Bool { fileManager.fileExists(atPath: url.path) }
        func file(_ folder: URL, _ suffix: String) -> URL { folder.appending(path: name + suffix) }
        var restored = true
        func move(_ from: URL, _ to: URL) {
            do {
                try fileManager.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if exists(to) { try fileManager.removeItem(at: to) }
                try fileManager.moveItem(at: from, to: to)
            } catch {
                restored = false
            }
        }
        for suffix in journal.incoming where exists(file(base, suffix)) && !exists(file(pending, suffix)) {
            move(file(base, suffix), file(pending, suffix))
        }
        for suffix in suffixes where exists(file(base, suffix)) {
            let originalNotMovedYet = journal.current.contains(suffix) && !exists(file(backup, suffix))
            if !originalNotMovedYet {
                move(file(base, suffix), backup.appending(path: "discarded").appending(path: name + suffix))
            }
        }
        for suffix in journal.current where exists(file(backup, suffix)) && !exists(file(base, suffix)) {
            move(file(backup, suffix), file(base, suffix))
        }
        guard restored else { return false }
        if exists(pending) {
            let held = heldFolder(for: storeURL)
            if exists(held) { try? fileManager.removeItem(at: held) }
            do {
                try fileManager.moveItem(at: pending, to: held)
                try Data(reason.rawValue.utf8).write(to: held.appending(path: "reason"))
            } catch {
                // held に移せなければ、準備ごと取りやめる（自動で入れ替え直さないことを優先する）
                try? fileManager.removeItem(at: pending)
            }
        }
        if (try? fileManager.contentsOfDirectory(atPath: backup.path))?.isEmpty ?? false {
            try? fileManager.removeItem(at: backup)
        }
        try? fileManager.removeItem(at: journalURL(for: storeURL))
        return true
    }

    /// 入れ替えられなかった記録があれば、その理由。
    static func heldFailure(storeURL: URL = FitLogSchema.storeURL, fileManager: FileManager = .default) -> ApplyFailure? {
        let held = heldFolder(for: storeURL)
        guard fileManager.fileExists(atPath: held.appending(path: storeURL.lastPathComponent).path) else { return nil }
        let raw = (try? Data(contentsOf: held.appending(path: "reason"))).flatMap { String(data: $0, encoding: .utf8) }
        return raw.flatMap(ApplyFailure.init(rawValue:)) ?? .interrupted
    }

    /// 入れ替えられなかった記録で、もう一度試す（次の起動で入れ替える）。本人が選んだときだけ呼ぶ。
    static func retryHeld(storeURL: URL = FitLogSchema.storeURL, fileManager: FileManager = .default) throws {
        let held = heldFolder(for: storeURL)
        let pending = pendingFolder(for: storeURL)
        try? fileManager.removeItem(at: held.appending(path: "reason"))
        if fileManager.fileExists(atPath: pending.path) { try fileManager.removeItem(at: pending) }
        try fileManager.moveItem(at: held, to: pending)
    }

    /// 入れ替えられなかった記録を取りやめる（今の記録はそのまま）。
    static func discardHeld(storeURL: URL = FitLogSchema.storeURL, fileManager: FileManager = .default) throws {
        let held = heldFolder(for: storeURL)
        if fileManager.fileExists(atPath: held.path) { try fileManager.removeItem(at: held) }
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
