import SwiftUI
import SwiftData
import UserNotifications

@main
struct FitLogApp: App {
    @Environment(\.scenePhase) private var scenePhase
    let container: ModelContainer
    /// 起動時の記録の入れ替えの結果（入れ替えた・入れ替えられなかったときに知らせる）
    private let importResult: StoreImport.ApplyResult
    @State private var showImportNotice: Bool
    /// 前回の入れ替えを元に戻しきれなかった（記録を守るため、通常の記録を開かずに復旧の画面だけを出す）
    private let recoveryBlocked: Bool

    init() {
        // 設定画面で読み込みを準備した記録があれば、ストアを開く前に入れ替える（今の記録は退避フォルダへ）。
        // 前回の入れ替えが途中で止まっていた・開けなかったときは元の記録に戻し、自動ではやり直さない
        let result = StoreImport.applyPendingIfNeeded()
        importResult = result
        _showImportNotice = State(initialValue: StoreImportSection.launchNotice(result) != nil)
        recoveryBlocked = result == .recoveryIncomplete || result == .holdIncomplete
        if recoveryBlocked {
            // 半端な記録を開かない（開くと -wal ができ、続きから戻すときに取り違える）。画面用に空の一時ストアだけ作る
            do {
                container = try ModelContainer(for: Schema(FitLogSchema.models),
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            } catch {
                fatalError("ModelContainer の初期化に失敗しました: \(error)")
            }
        } else {
            do {
                container = try ModelContainer(for: Schema(FitLogSchema.models))
            } catch {
                fatalError("ModelContainer の初期化に失敗しました: \(error)")
            }
            // 初回起動時のシード投入（種目カタログ＋デフォルト設定）。
            let context = ModelContext(container)
            CatalogSeed.seedIfNeeded(context: context)
            DefaultsSeed.seedIfNeeded(context: context)
        }
        // アプリを開いている間も休憩終了の通知を出す
        UNUserNotificationCenter.current().delegate = ForegroundNotificationDelegate.shared
        // 種目の動画や休憩のビープで、ほかのアプリの音楽を止めない（音楽に重ねる）
        MixingAudio.configure()
        // 下部タブ・ナビゲーションバーを配色にそろえる（端末のライト／ダークに連動。段階10）
        AppAppearance.apply()
    }

    var body: some Scene {
        WindowGroup {
            if recoveryBlocked {
                StoreRecoveryView(kind: importResult)
            } else {
                mainContent
            }
        }
        .modelContainer(container)
    }

    private var mainContent: some View {
        ContentView()
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    // ロック画面のトレーニング表示を、記録にある実施中のトレーニングに合わせる
                    // （再起動で残った古い表示や、裏で終わった休憩を片づける）。読めなければ触らない
                    do {
                        let snapshot = try WorkoutStore(context: container.mainContext).activeLiveSnapshot()
                        WorkoutLiveActivity.shared.syncOnForeground(snapshot)
                    } catch {
                        // 実施中のトレーニングを読めなかったときは、表示をそのままにする
                    }
                }
            }
            .alert(StoreImportSection.launchNotice(importResult)?.title ?? "", isPresented: $showImportNotice) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(StoreImportSection.launchNotice(importResult)?.message ?? "")
            }
    }
}
