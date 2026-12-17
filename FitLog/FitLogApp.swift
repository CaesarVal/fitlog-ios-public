import SwiftUI
import SwiftData
import UserNotifications

@main
struct FitLogApp: App {
    @Environment(\.scenePhase) private var scenePhase
    let container: ModelContainer

    init() {
        // 設定画面で読み込みを準備した記録があれば、ストアを開く前に入れ替える（今の記録は退避フォルダへ）
        StoreImport.applyPendingIfNeeded()
        do {
            container = try ModelContainer(for: Schema(FitLogSchema.models))
        } catch {
            fatalError("ModelContainer の初期化に失敗しました: \(error)")
        }
        // 初回起動時のシード投入（種目カタログ＋デフォルト設定）。
        let context = ModelContext(container)
        CatalogSeed.seedIfNeeded(context: context)
        DefaultsSeed.seedIfNeeded(context: context)
        // アプリを開いている間も休憩終了の通知を出す
        UNUserNotificationCenter.current().delegate = ForegroundNotificationDelegate.shared
        // 種目の動画や休憩のビープで、ほかのアプリの音楽を止めない（音楽に重ねる）
        MixingAudio.configure()
        // 下部タブ・ナビゲーションバーを配色にそろえる（端末のライト／ダークに連動。段階10）
        AppAppearance.apply()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        RestCountdownLiveActivity.shared.clearExpiredOnForeground()
                    }
                }
        }
        .modelContainer(container)
    }
}
