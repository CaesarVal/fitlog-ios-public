import SwiftUI
import UniformTypeIdentifiers

/// S22 設定の「記録の読み込み」（2026-12-17 本人決定）。
/// バックアップから取り出した default.store（あれば default.store-wal・-shm も）を「ファイル」から選び、
/// 中身（記録の件数・最新の日付）を見せてから、次の起動で入れ替える準備をする。
/// 今の記録は消さずに退避する。入れ替えはアプリを開き直したときに行う（開いている間は置き換えない）。
struct StoreImportSection: View {
    @State private var showPicker = false
    @State private var prepared: StoreImport.Prepared?
    /// 確認の表示（閉じる順序に左右されないよう、prepared とは分けて持つ）
    @State private var showConfirm = false
    @State private var errorMessage: String?
    @State private var staged = false
    @State private var hasPending = StoreImport.hasPending()
    /// 前回入れ替えられなかった記録があれば、その理由（本人が「もう一度」か「取りやめる」を選ぶまで残す）
    @State private var heldFailure = StoreImport.heldFailure()
    @State private var working = false

    var body: some View {
        Section {
            if let heldFailure, !hasPending {
                Label("前回の読み込みは入れ替えられませんでした", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.text)
                Text(Self.reasonText(heldFailure) + "今の記録はそのままです。")
                    .font(.footnote)
                    .foregroundStyle(Theme.subtext)
                Button("もう一度読み込む") {
                    do {
                        try StoreImport.retryHeld()
                        staged = true
                    } catch {
                        errorMessage = Self.stageErrorMessage(error)
                    }
                    refresh()
                }
                Button("読み込みを取りやめる", role: .destructive) {
                    do {
                        try StoreImport.discardHeld()
                    } catch {
                        errorMessage = "取りやめられませんでした。もう一度お試しください。"
                    }
                    refresh()
                }
            }
            if hasPending {
                Label("読み込みの準備ができています", systemImage: "clock.arrow.circlepath")
                    .foregroundStyle(Theme.text)
                Button("準備を取り消す", role: .destructive) {
                    do {
                        try StoreImport.cancelPending()
                    } catch {
                        errorMessage = "取り消せませんでした。もう一度お試しください。"
                    }
                    refresh()
                }
            }
            Button {
                showPicker = true
            } label: {
                Label(working ? "確かめています…" : "バックアップから記録を読み込む", systemImage: "square.and.arrow.down")
            }
            .disabled(working)
        } header: {
            Text("記録の読み込み")
        } footer: {
            Text("バックアップから取り出した default.store を選びます。default.store-wal と default.store-shm があれば、一緒に選んでください。読み込むと、今の記録は消さずに退避し、アプリを開き直したときに入れ替わります。")
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): check(urls)
            case .failure: errorMessage = "ファイルを開けませんでした。もう一度お試しください。"
            }
        }
        .alert("この記録を読み込みますか？", isPresented: $showConfirm) {
            Button("読み込む") { stage() }
            Button("キャンセル", role: .cancel) { discard() }
        } message: {
            Text(prepared.map { Self.previewText($0.preview) } ?? "")
        }
        .alert("準備ができました", isPresented: $staged) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("アプリを完全に終了してから開き直すと、記録が入れ替わります（アプリの切り替え画面で上へスワイプして終了します）。開き直すまで、新しい記録は付けないでください。")
        }
        .alert("読み込めませんでした", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func check(_ urls: [URL]) {
        working = true
        // 「ファイル」で選んだものは、使う間だけ読める（security-scoped）
        let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            accessed.forEach { $0.stopAccessingSecurityScopedResource() }
            working = false
        }
        do {
            discard()
            prepared = try StoreImport.prepare(urls)
            showConfirm = true
        } catch let failure as StoreImport.Failure {
            errorMessage = Self.message(for: failure)
        } catch {
            errorMessage = Self.message(for: .cannotCopy)
        }
    }

    private func stage() {
        guard let prepared else { return }
        do {
            try StoreImport.stage(prepared)
            staged = true
        } catch {
            errorMessage = Self.stageErrorMessage(error)
        }
        self.prepared = nil
        refresh()
    }

    private func refresh() {
        hasPending = StoreImport.hasPending()
        heldFailure = StoreImport.heldFailure()
    }

    private func discard() {
        if let prepared {
            try? FileManager.default.removeItem(at: prepared.folder.deletingLastPathComponent())
        }
        prepared = nil
    }

    static func previewText(_ preview: StoreImport.Preview) -> String {
        var lines = ["トレーニング記録 \(preview.sessions)件（うち完了 \(preview.completedSessions)件）",
                     "ルーティン \(preview.routines)件"]
        if let latest = preview.latestSessionDate {
            lines.append("最新の記録: \(latest.formatted(.dateTime.year().month().day().locale(Locale(identifier: "ja_JP"))))")
        }
        if !preview.hasWAL {
            lines.append("default.store-wal が選ばれていません。バックアップにあれば一緒に選ばないと、最後のほうの記録が欠けることがあります。")
        }
        lines.append("読み込むと、今の記録は消さずに退避し、アプリを開き直したときにこの記録へ入れ替わります。")
        return lines.joined(separator: "\n")
    }

    /// 入れ替えられなかった理由の一文。
    static func reasonText(_ failure: StoreImport.ApplyFailure) -> String {
        switch failure {
        case .cannotMove: return "ファイルを移せなかったので、元の記録に戻しました。"
        case .cannotOpen: return "読み込む記録を開けなかったので、元の記録に戻しました。"
        case .interrupted: return "前回の入れ替えが途中で止まっていたので、元の記録に戻しました。"
        case .cannotRecord: return "入れ替えの経過を書き残せなかったので、元の記録のままにしました。"
        }
    }

    /// 起動時の入れ替えの結果を知らせる文（何もしなかったときは nil）。
    static func launchNotice(_ result: StoreImport.ApplyResult) -> (title: String, message: String)? {
        switch result {
        case .nothing, .recoveryIncomplete, .holdIncomplete:
            // 元に戻しきれなかったときは、知らせではなく復旧の画面（StoreRecoveryView）を出す
            return nil
        case .applied:
            return ("記録を読み込みました", "前の記録は消さずに退避しています。")
        case .failed(let failure):
            return ("記録を入れ替えられませんでした",
                    reasonText(failure) + "今の記録はそのままです。設定の「記録の読み込み」で、もう一度読み込むか、取りやめるかを選べます。")
        }
    }

    /// 準備（stage・もう一度読み込む）に失敗したときの文。
    static func stageErrorMessage(_ error: Error) -> String {
        if let failure = error as? StoreImport.Failure, failure == .previousRunNotSettled {
            return message(for: failure)
        }
        return "準備できませんでした。今の記録はそのままです。もう一度お試しください。"
    }

    static func message(for failure: StoreImport.Failure) -> String {
        switch failure {
        case .noStoreFile: return "default.store が選ばれていません。default.store を選んでください。"
        case .multipleStoreFiles: return "記録のファイルが2つ以上選ばれています。default.store（と、その -wal・-shm）だけを選んでください。"
        case .notSQLite: return "選んだファイルは FIT LOG の記録ではありません。"
        case .cannotOpen: return "FIT LOG の記録として開けませんでした。今の記録はそのままです。"
        case .empty: return "トレーニング記録もルーティンも入っていません。空の記録では入れ替えません。"
        case .cannotCopy: return "ファイルを読み込めませんでした。iCloud にある場合は、ダウンロードが終わってからもう一度お試しください。"
        case .previousRunNotSettled: return "前回の記録の入れ替えの後片づけが終わっていません。アプリを完全に終了して開き直してから、もう一度お試しください。今の記録はそのままです。"
        }
    }
}
