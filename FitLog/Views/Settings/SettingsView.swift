import SwiftUI
import SwiftData

/// S22 設定（SPEC.md §3 S22【確】）。マイページ右上のギアから開く。
/// 一般設定: 通知設定（S23）／ホームのダッシュボード設定（S24）／部位ごとの休息期間設定（S21）。
/// 休息期間設定へは、ホームの部位カードのギアからも入れる（導線2か所）。
/// その下に「記録の読み込み」（バックアップの default.store から。StoreImportSection）。
struct SettingsView: View {
    var body: some View {
        List {
            Section("一般設定") {
                NavigationLink(value: AppRoute.notificationSettings) {
                    Label("通知設定", systemImage: "bell")
                }
                NavigationLink(value: AppRoute.dashboardSettings) {
                    Label("ホームのダッシュボード設定", systemImage: "square.grid.2x2")
                }
                NavigationLink(value: AppRoute.restSettings) {
                    Label("部位ごとの休息期間設定", systemImage: "figure.cooldown")
                }
            }
            StoreImportSection()
        }
        .themedListBackground()
        .background(Theme.background)
        .navigationTitle("設定")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// S23 通知設定（SPEC.md §3 S23【確】）。本作の通知は休憩タイマーだけ（お知らせ・ルーティン配信は作らない）。
struct NotificationSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var enabled = true
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var saveFailed = false

    var body: some View {
        Group {
            if loadFailed {
                LoadFailedView(retry: reload)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        Toggle("休憩タイマー", isOn: Binding(get: { enabled }, set: set))
                            .disabled(!loaded)
                    } footer: {
                        Text("休憩タイマーが終わったときに通知します。端末の設定でこのアプリの通知を許可していないと届きません。")
                    }
                }
                .themedListBackground()
            }
        }
        .background(Theme.background)
        .navigationTitle("通知設定")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
    }

    private func set(_ value: Bool) {
        guard WorkoutStore(context: modelContext).setRestTimerNotificationAndSave(value) else {
            saveFailed = true
            return
        }
        enabled = value
        // オフにしたら、予約済みの休憩終了の通知も取り消す。
        if !value { RestNotifier.shared.cancel() }
    }

    private func reload() {
        do {
            enabled = try WorkoutStore(context: modelContext).notificationSetting().restTimerEnabled
            loaded = true
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }
}

/// S24 ダッシュボード設定（SPEC.md §3 S24【確】）。ホームのカード3種の表示オン/オフと並び順（ドラッグ）。
struct DashboardSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var cards: [DashboardCardSetting] = []
    @State private var loadFailed = false
    @State private var saveFailed = false
    @State private var editMode: EditMode = .inactive

    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        Group {
            if loadFailed {
                LoadFailedView(retry: reload)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        ForEach(cards) { card in
                            Toggle(card.cardType.displayName, isOn: Binding(
                                get: { card.isVisible },
                                set: { if !store.setCardVisibleAndSave(card, visible: $0) { saveFailed = true } }
                            ))
                            .disabled(editMode.isEditing)
                        }
                        .onMove(perform: move)
                    } footer: {
                        Text("オンにしたカードが、この順番でホームに出ます。「並び替え」でドラッグして順番を変えられます。")
                    }
                }
                .themedListBackground()
                .environment(\.editMode, $editMode)
            }
        }
        .background(Theme.background)
        .navigationTitle("ダッシュボード設定")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "完了" : "並び替え") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                }
            }
        }
        .onAppear(perform: reload)
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        if store.moveCardsAndSave(cards, from: source, to: destination) {
            cards = RestSettingsRule.moved(cards, from: source, to: destination)
        } else {
            saveFailed = true
        }
    }

    private func reload() {
        do {
            cards = try store.dashboardCards()
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }
}
