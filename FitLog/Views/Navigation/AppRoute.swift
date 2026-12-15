import SwiftUI

/// ホームから開く画面の行き先（SPEC.md §2）。
/// `NavigationStack(path:)` に積む値で、同じ行き先はカレンダーの FAB からも使う。
enum AppRoute: Hashable {
    /// S25 日別記録ビュー（FAB「本日の記録を見る」。§3 S25【確】）
    case dailyRecords(day: Date)
    /// S04 種目追加ハブ（FAB「トレーニングを記録」）
    case addTraining(day: Date)
    /// S05 履歴から読み込む
    case historySelect(day: Date)
    /// S06 メニューから選択
    case menuSelect(day: Date)
    /// S08 トレーニング編集（予定）／S09 実施中。セッションの状態で出し分ける。
    /// 実施中のセッションがあるときは FAB からここへ戻る（§5 中断復帰）
    case workout(sessionId: UUID)
    /// S13 記録詳細（終了後。S25 のカードの ＞ からも開く）
    case sessionDetail(sessionId: UUID)
    /// S03 カラダ記録（FAB「カラダを記録」。HealthKit の値を表示）
    case bodyRecord
    /// S23 通知設定（ホームのベル。§3 S01）
    case notificationSettings
    /// S18 マイページ（ホームのプロフィールアイコン）
    case myPage
    /// S21 休息期間設定（ホームの「部位ごとの休息期間」のギアと、S22 設定の2か所から）
    case restSettings
    /// S22 設定（マイページ右上のギア）
    case settings
    /// S24 ダッシュボード設定（S22 から）
    case dashboardSettings
    /// S07 ルーティンから選択（S04 から。選んだルーティンをその日の予定へ読み込む）
    case routineSelect(day: Date)
    /// S19 ルーティン作成（名前を入れてから種目を選ぶ）
    case routineCreate
    /// S20 ルーティン編集
    case routineEdit(routineId: UUID)
    /// S19/S20 からメニューを選んでルーティンへ足す（S06 と同じ画面）
    case routineMenuSelect(routineId: UUID)
    /// S19/S20 から履歴を選んでルーティンへ足す（S05 と同じ画面）
    case routineHistorySelect(routineId: UUID)
    /// S08/S09 からメニューを選んで、そのトレーニングの末尾へ足す（S06 と同じ画面。2026-12-16 本人要望）
    case workoutMenuSelect(sessionId: UUID)
    /// S08/S09 から履歴を選んで、そのトレーニングの末尾へ足す（S05 と同じ画面。2026-12-16 本人要望）
    case workoutHistorySelect(sessionId: UUID)
}

/// 種目を選ぶ画面（S05/S06）の行き先。トレーニングの予定か、ルーティンか。
enum PickDestination: Hashable {
    case session(day: Date)
    case routine(id: UUID)
    /// 開いているトレーニング（S08/S09）の末尾へ足す
    case workout(sessionId: UUID)
}

extension AppRoute {
    /// 行き先の画面。まだ実装していない画面は仮表示にする。
    @ViewBuilder
    var destination: some View {
        switch self {
        case .dailyRecords(let day):
            DailyRecordsView(initialDay: day)
        case .addTraining(let day):
            AddTrainingHubView(day: day)
        case .historySelect(let day):
            HistorySelectView(destination: .session(day: day))
        case .menuSelect(let day):
            MenuSelectView(destination: .session(day: day))
        case .workout(let sessionId):
            SessionEditorView(sessionId: sessionId)
        case .sessionDetail(let sessionId):
            SessionDetailView(sessionId: sessionId)
        case .bodyRecord:
            BodyRecordView()
        case .notificationSettings:
            NotificationSettingsView()
        case .myPage:
            MyPageView()
        case .restSettings:
            RestSettingsView()
        case .settings:
            SettingsView()
        case .dashboardSettings:
            DashboardSettingsView()
        case .routineSelect(let day):
            RoutineSelectView(day: day)
        case .routineCreate:
            RoutineCreateView()
        case .routineEdit(let routineId):
            RoutineEditView(routineId: routineId)
        case .routineMenuSelect(let routineId):
            MenuSelectView(destination: .routine(id: routineId))
        case .routineHistorySelect(let routineId):
            HistorySelectView(destination: .routine(id: routineId))
        case .workoutMenuSelect(let sessionId):
            MenuSelectView(destination: .workout(sessionId: sessionId))
        case .workoutHistorySelect(let sessionId):
            HistorySelectView(destination: .workout(sessionId: sessionId))
        }
    }

    /// 「12月12日 トレーニング」のような見出し。
    static func dayTitle(_ day: Date, suffix: String, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let month = calendar.component(.month, from: day)
        let date = calendar.component(.day, from: day)
        return "\(month)月\(date)日\(suffix)"
    }
}

/// まだ実装していない画面の仮表示。
struct PendingScreen: View {
    let title: String
    let screenId: String
    let stage: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "hammer")
                .font(.largeTitle)
                .foregroundStyle(Theme.accent)
            Text("\(screenId) は\(stage)で実装します。")
                .font(.subheadline)
                .foregroundStyle(Theme.subtext)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 画面遷移の状態。ホームの NavigationStack が持ち、行き先の画面から環境値で使う。
@Observable
final class AppNavigator {
    var path: [AppRoute] = []

    /// 画面を積む。
    func push(_ route: AppRoute) {
        path.append(route)
    }

    /// 種目の追加が終わったら、S04/S05/S06/S07 を閉じてトレーニング編集へ進む。
    /// 戻るボタンで選択画面に戻らないようにするため。
    func showWorkout(sessionId: UUID) {
        while let last = path.last, last.isPicker {
            path.removeLast()
        }
        path.append(.workout(sessionId: sessionId))
    }

    /// トレーニングを終えたら、編集画面を記録詳細（S13）に置き換える。
    func showDetail(sessionId: UUID) {
        if let last = path.last, case .workout = last {
            path.removeLast()
        }
        path.append(.sessionDetail(sessionId: sessionId))
    }

    /// ルーティンに種目を足し終えたら、作成・選択の画面を閉じてルーティン編集（S20）を開く。
    /// すでにその編集画面の上にいれば、そこへ戻るだけ。
    func showRoutine(id: UUID) {
        while let last = path.last, last.isRoutinePicker {
            path.removeLast()
        }
        if path.last != .routineEdit(routineId: id) {
            path.append(.routineEdit(routineId: id))
        }
    }

    /// トレーニング画面（S08/S09）から種目を足し終えたら、選択画面を閉じてそのトレーニング画面へ戻る。
    func returnToWorkout(sessionId: UUID) {
        while let last = path.last, last.isWorkoutPicker {
            path.removeLast()
        }
        if path.last != .workout(sessionId: sessionId) {
            path.append(.workout(sessionId: sessionId))
        }
    }

    /// 1つ前の画面へ戻る。
    func pop() {
        if !path.isEmpty { path.removeLast() }
    }
}

extension AppRoute {
    /// 種目を選ぶ途中の画面（S04 とその先の選択画面）。
    var isPicker: Bool {
        switch self {
        case .addTraining, .historySelect, .menuSelect, .routineSelect: return true
        default: return false
        }
    }

    /// トレーニング画面から種目を足す途中の画面。
    var isWorkoutPicker: Bool {
        switch self {
        case .workoutMenuSelect, .workoutHistorySelect: return true
        default: return false
        }
    }

    /// ルーティンを作る・種目を足す途中の画面（S19 とその先の選択画面）。
    var isRoutinePicker: Bool {
        switch self {
        case .routineCreate, .routineMenuSelect, .routineHistorySelect: return true
        default: return false
        }
    }
}

/// 起動時の中断復帰（SPEC.md §5）。実施中のセッションがあれば S09 を開く。
enum ResumeRule {
    static func route(activeSessionId: UUID?) -> AppRoute? {
        activeSessionId.map { .workout(sessionId: $0) }
    }

    /// 取得の結果から決める。取得に失敗したら .failed（再試行を促す。新しい記録へは進まない）。
    static func decide(_ result: Result<UUID?, Error>) -> ResumeDecision {
        switch result {
        case .success(let id): return route(activeSessionId: id).map(ResumeDecision.open) ?? .none
        case .failure: return .failed
        }
    }
}

/// 中断復帰・FAB の行き先の判断。
enum ResumeDecision: Equatable {
    case open(AppRoute)
    case none
    case failed
}
