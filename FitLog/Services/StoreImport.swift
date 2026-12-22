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
        /// 前回の入れ替えの後片づけが終わっていない（新しい準備を、前回の後片づけに消されないよう受け付けない）
        case previousRunNotSettled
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
        try settlePreviousRun(storeURL: storeURL, fileManager: fileManager)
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

    /// 前回の入れ替えの後片づけ（done・restored の途中経過）が残っていれば、いま済ませる。
    /// 済ませられなければ投げる。残ったまま新しい準備を置くと、次の起動で前回の後片づけが
    /// 新しい準備を消したり held へ移したりするため（2026-12-22 レビュー修正）。
    /// アプリを開いている間に残りうるのは done・restored だけ（moving・placed なら記録を開かずに止まっている）。
    static func settlePreviousRun(storeURL: URL = FitLogSchema.storeURL, fileManager: FileManager = .default) throws {
        switch journalState(storeURL: storeURL, fileManager: fileManager) {
        case .none:
            return
        case .unreadable:
            throw Failure.previousRunNotSettled
        case .found(let journal):
            switch journal.phase {
            case .done:
                finish(storeURL: storeURL, fileManager: fileManager)
            case .restored:
                completeRestore(journal, storeURL: storeURL, fileManager: fileManager)
            case .moving, .placed:
                throw Failure.previousRunNotSettled
            }
        }
        if fileManager.fileExists(atPath: journalURL(for: storeURL).path) { throw Failure.previousRunNotSettled }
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
        /// 入れ替えが済んだことを書き残せなかった（書き残せないまま使うと次の起動で取り違えるので、元に戻した）
        case cannotRecord
    }

    enum ApplyResult: Equatable {
        case nothing
        /// 入れ替えた。前の記録は backup に退避した
        case applied(backup: URL)
        /// 入れ替えられず、元の記録に戻した。読み込む記録は held に残し、自動ではやり直さない
        case failed(ApplyFailure)
        /// 元の記録に戻しきれなかった（または途中経過を読めない）。記録を守るため、通常の記録は開かない。
        /// ファイルは動かしたところで止めてあり、次の起動か「もう一度復旧する」で続きから戻す
        case recoveryIncomplete
        /// 入れ替えを始められず（途中経過を書けない）、読み込む記録を held へ移して保留にもできなかった。
        /// 記録はまだ何も動かしていないが、このまま通常の記録を開くと次の起動で準備が自動で入れ替わり、
        /// その間の記録が隠れるので、通常の記録は開かない。「もう一度試す」で保留にする
        case holdIncomplete
    }

    /// 入れ替えの途中経過。動かす前に書き、段階が進むたびに書き換える。
    struct Journal: Codable, Equatable {
        enum Phase: String, Codable {
            /// ファイルを動かしている途中
            case moving
            /// 置き終えて、開けるか確かめている途中
            case placed
            /// 入れ替えが済んだ（後片づけだけ残っている）
            case done
            /// 元の記録に戻し終えた（読み込む記録を held へ移す後片づけだけ残っている）。
            /// ここから先はファイルの場所で見分け直さない（元の本体を読み込む記録と取り違えないため）
            case restored
        }

        var phase: Phase
        /// 退避フォルダの名前（FitLogImport の中）
        var backup: String
        /// 入れ替える前にあった今の記録のファイル（"" = 本体、"-wal"、"-shm"）
        var current: [String]
        /// 置く記録のファイル
        var incoming: [String]
        /// 元に戻した理由（restored のとき）
        var reason: ApplyFailure?
    }

    /// 途中経過の読み取り結果。
    enum JournalState: Equatable {
        case none
        case found(Journal)
        /// ファイルはあるが読めない（どこまで動いたか分からないので、ファイルに触らない）
        case unreadable
    }

    static func journalState(storeURL: URL, fileManager: FileManager = .default) -> JournalState {
        let url = journalURL(for: storeURL)
        guard fileManager.fileExists(atPath: url.path) else { return .none }
        guard let data = fileManager.contents(atPath: url.path),
              let journal = try? JSONDecoder().decode(Journal.self, from: data) else { return .unreadable }
        return .found(journal)
    }

    static func readJournal(storeURL: URL, fileManager: FileManager = .default) -> Journal? {
        if case .found(let journal) = journalState(storeURL: storeURL, fileManager: fileManager) { return journal }
        return nil
    }

    /// 途中経過を書く（書き終えるまで前の内容が残るように、まとめて書く）。
    static func writeJournal(_ journal: Journal, storeURL: URL, fileManager: FileManager = .default) throws {
        let data = try JSONEncoder().encode(journal)
        try fileManager.createDirectory(at: importRoot(for: storeURL), withIntermediateDirectories: true)
        guard fileManager.createFile(atPath: journalURL(for: storeURL).path, contents: data) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// 前回の入れ替えが途中で止まっていれば、続きから元に戻す。途中経過がなければ nil。
    /// 何度呼んでも同じところへ着く（途中で止まっても、次に呼べば続きから進む）。
    static func recoverIfNeeded(storeURL: URL = FitLogSchema.storeURL,
                                fileManager: FileManager = .default) -> ApplyResult? {
        switch journalState(storeURL: storeURL, fileManager: fileManager) {
        case .none:
            return nil
        case .unreadable:
            return .recoveryIncomplete
        case .found(let journal):
            switch journal.phase {
            case .done:
                finish(storeURL: storeURL, fileManager: fileManager)
                return .nothing
            case .restored:
                completeRestore(journal, storeURL: storeURL, fileManager: fileManager)
                return .failed(journal.reason ?? .interrupted)
            case .moving, .placed:
                return rollBack(journal, reason: .interrupted, storeURL: storeURL, fileManager: fileManager)
                    ? .failed(.interrupted) : .recoveryIncomplete
            }
        }
    }

    /// 次の起動で入れ替える準備があれば、ModelContainer を作る前に入れ替える。
    /// 1. 前回の入れ替えが途中で止まっていたら、元の記録に戻す（読み込む記録は held に残す）
    /// 2. 今の本体・-wal・-shm をまとめて退避フォルダへ移し、準備したものを置く
    /// 3. 置いた記録を開いて確かめる。開けなければ元の記録に戻す
    /// 失敗したら準備は held へ移し、次の起動で自動ではやり直さない（その間に付けた記録を隠さないため）。
    /// 元に戻しきれなければ recoveryIncomplete を返す。そのときは通常の記録を開かない。
    @discardableResult
    static func applyPendingIfNeeded(storeURL: URL = FitLogSchema.storeURL, now: Date = Date(),
                                     fileManager: FileManager = .default,
                                     open: (URL) throws -> Void = verifyOpens) -> ApplyResult {
        if let recovered = recoverIfNeeded(storeURL: storeURL, fileManager: fileManager) { return recovered }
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
        func undo(_ reason: ApplyFailure) -> ApplyResult {
            rollBack(journal, reason: reason, storeURL: storeURL, fileManager: fileManager)
                ? .failed(reason) : .recoveryIncomplete
        }
        do {
            try fileManager.createDirectory(at: backup, withIntermediateDirectories: true)
            try writeJournal(journal, storeURL: storeURL, fileManager: fileManager)
        } catch {
            // まだ何も動かしていない。途中経過を書けないまま動かすと止まったときに戻せないので、入れ替えない。
            // 読み込む記録は held へ移し、次の起動で自動ではやり直さない。移せなければ通常の記録を開かない
            try? fileManager.removeItem(at: journalURL(for: storeURL))
            try? fileManager.removeItem(at: backup)
            return holdPending(reason: .cannotRecord, storeURL: storeURL, fileManager: fileManager)
                ? .failed(.cannotRecord) : .holdIncomplete
        }
        do {
            for suffix in journal.current {
                try fileManager.moveItem(at: base.appending(path: name + suffix), to: backup.appending(path: name + suffix))
            }
            for suffix in journal.incoming {
                try fileManager.moveItem(at: pending.appending(path: name + suffix), to: base.appending(path: name + suffix))
            }
            journal.phase = .placed
            try writeJournal(journal, storeURL: storeURL, fileManager: fileManager)
        } catch {
            return undo(.cannotMove)
        }
        do {
            try open(storeURL)
        } catch {
            return undo(.cannotOpen)
        }
        var done = journal
        done.phase = .done
        do {
            try writeJournal(done, storeURL: storeURL, fileManager: fileManager)
        } catch {
            // 済んだことを書き残せない。途中経過を消せれば済んだとみなし、消せなければ途中経過に合わせて元に戻す
            // （残った「開いて確かめている途中」のまま使うと、次の起動で入れ替えた記録を取り違える）
            do {
                try fileManager.removeItem(at: journalURL(for: storeURL))
            } catch {
                return undo(.cannotRecord)
            }
        }
        finish(storeURL: storeURL, fileManager: fileManager)
        return .applied(backup: backup)
    }

    /// 準備を held へ移して保留にする（次の起動で自動では入れ替えない）。移せたら true。
    static func holdPending(reason: ApplyFailure, storeURL: URL = FitLogSchema.storeURL,
                            fileManager: FileManager = .default) -> Bool {
        let pending = pendingFolder(for: storeURL)
        let held = heldFolder(for: storeURL)
        do {
            if fileManager.fileExists(atPath: held.path) { try fileManager.removeItem(at: held) }
            try fileManager.moveItem(at: pending, to: held)
        } catch {
            return false
        }
        _ = fileManager.createFile(atPath: held.appending(path: "reason").path, contents: Data(reason.rawValue.utf8))
        return true
    }

    /// 通常の記録を開かずに止まっている（recoveryIncomplete・holdIncomplete）ときの「もう一度試す」。
    /// 途中経過があれば続きから元に戻し、なければ残っている準備を保留にする。nil なら、もう止める理由はない。
    static func resumeBlocked(storeURL: URL = FitLogSchema.storeURL,
                              fileManager: FileManager = .default) -> ApplyResult? {
        if let recovered = recoverIfNeeded(storeURL: storeURL, fileManager: fileManager) { return recovered }
        guard hasPending(storeURL: storeURL, fileManager: fileManager) else { return nil }
        return holdPending(reason: .cannotRecord, storeURL: storeURL, fileManager: fileManager)
            ? .failed(.cannotRecord) : .holdIncomplete
    }

    /// 置いた記録が FIT LOG の記録として開けるか（開けなければ投げる）。
    static func verifyOpens(_ url: URL) throws {
        let container = try ModelContainer(for: Schema(FitLogSchema.models),
                                           configurations: ModelConfiguration(url: url))
        _ = try ModelContext(container).fetchCount(FetchDescriptor<WorkoutSession>())
    }

    /// 入れ替えが済んだあとの後片づけ（途中経過を先に消す）。
    private static func finish(storeURL: URL, fileManager: FileManager) {
        try? fileManager.removeItem(at: journalURL(for: storeURL))
        try? fileManager.removeItem(at: pendingFolder(for: storeURL))
        try? fileManager.removeItem(at: heldFolder(for: storeURL))
    }

    /// 元の記録に戻す。戻せた（通常の記録を開いてよい）なら true。
    /// moving・placed のときは、どこまで動かしたかをファイルのある場所で見分ける。
    /// - 置いた記録（本体の場所にあり、準備にないもの）は準備へ戻す
    /// - 開いたときにできた -wal・-shm など、元の記録でないものは退避フォルダの discarded へよける（消さない）
    /// - 退避した元の記録を本体の場所へ戻す
    /// どれかで失敗したら、そこで止めて false（途中経過は残し、次に続きから戻す）。
    /// 戻し終えたら、先に restored と書き残してから、読み込む記録を held へ移す。restored を書けなければ false。
    @discardableResult
    static func rollBack(_ journal: Journal, reason: ApplyFailure, storeURL: URL,
                         fileManager: FileManager = .default) -> Bool {
        var journal = journal
        if journal.phase != .restored {
            let base = storeURL.deletingLastPathComponent()
            let name = storeURL.lastPathComponent
            let pending = pendingFolder(for: storeURL)
            let held = heldFolder(for: storeURL)
            let backup = importRoot(for: storeURL).appending(path: journal.backup)
            func exists(_ url: URL) -> Bool { fileManager.fileExists(atPath: url.path) }
            func file(_ folder: URL, _ suffix: String) -> URL { folder.appending(path: name + suffix) }
            func move(_ from: URL, _ to: URL) -> Bool {
                do {
                    try fileManager.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if exists(to) { try fileManager.removeItem(at: to) }
                    try fileManager.moveItem(at: from, to: to)
                    return true
                } catch {
                    return false
                }
            }
            // 読み込む記録の置き場所。準備がなく held だけあれば、held へ移したところで止まっている
            let source = !exists(pending) && exists(held) ? held : pending
            for suffix in journal.incoming where exists(file(base, suffix)) && !exists(file(source, suffix)) {
                guard move(file(base, suffix), file(source, suffix)) else { return false }
            }
            for suffix in suffixes where exists(file(base, suffix)) {
                let originalNotMovedYet = journal.current.contains(suffix) && !exists(file(backup, suffix))
                if !originalNotMovedYet {
                    guard move(file(base, suffix), backup.appending(path: "discarded").appending(path: name + suffix))
                    else { return false }
                }
            }
            for suffix in journal.current where exists(file(backup, suffix)) && !exists(file(base, suffix)) {
                guard move(file(backup, suffix), file(base, suffix)) else { return false }
            }
            journal.phase = .restored
            journal.reason = reason
            do {
                try writeJournal(journal, storeURL: storeURL, fileManager: fileManager)
            } catch {
                // 戻したことを書き残せないまま記録を開くと、開いたときにできた -wal を次の起動でよけてしまう
                return false
            }
        }
        completeRestore(journal, storeURL: storeURL, fileManager: fileManager)
        return true
    }

    /// 元に戻し終えたあとの後片づけ。読み込む記録を held へ移し、理由を残して途中経過を消す。
    /// 途中で止まっても、途中経過（restored）が残るので次の起動で続きから行う。ファイルの場所で見分け直さない。
    private static func completeRestore(_ journal: Journal, storeURL: URL, fileManager: FileManager) {
        let pending = pendingFolder(for: storeURL)
        let held = heldFolder(for: storeURL)
        let backup = importRoot(for: storeURL).appending(path: journal.backup)
        if fileManager.fileExists(atPath: pending.path) {
            do {
                if fileManager.fileExists(atPath: held.path) { try fileManager.removeItem(at: held) }
                try fileManager.moveItem(at: pending, to: held)
            } catch {
                return
            }
        }
        if fileManager.fileExists(atPath: held.path) {
            let reason = Data((journal.reason ?? .interrupted).rawValue.utf8)
            guard fileManager.createFile(atPath: held.appending(path: "reason").path, contents: reason) else { return }
        }
        if (try? fileManager.contentsOfDirectory(atPath: backup.path))?.isEmpty ?? false {
            try? fileManager.removeItem(at: backup)
        }
        try? fileManager.removeItem(at: journalURL(for: storeURL))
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
        try settlePreviousRun(storeURL: storeURL, fileManager: fileManager)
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
