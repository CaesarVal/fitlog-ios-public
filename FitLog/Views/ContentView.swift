import SwiftUI

/// 下部タブは4つ（SPEC.md §2）。参考アプリのコードタブは作らない。
struct ContentView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("ホーム", systemImage: "house.fill") }
            CalendarView()
                .tabItem { Label("カレンダー", systemImage: "calendar") }
            MenuView()
                .tabItem { Label("メニュー", systemImage: "list.bullet") }
            RoutineView()
                .tabItem { Label("ルーティン", systemImage: "repeat") }
        }
        .tint(Theme.primary)
        // 端末がダークモードでも、アプリ内（シート・メニュー・標準部品を含む）はライト外観に統一する
        .preferredColorScheme(.light)
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Exercise.self, WorkoutSession.self, Routine.self], inMemory: true)
}
