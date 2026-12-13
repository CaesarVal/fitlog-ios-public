import SwiftUI
import Charts
import SwiftData

/// 体重グラフ用の1点。
struct WeightPoint: Identifiable {
    var id: Date { date }
    let date: Date
    let weightKg: Double
}

/// ホーム（SPEC.md §3 S01）。カード3枚＋FAB。
/// 体重は HealthKit、週間目標と休息は記録（WorkoutStore+Home）から計算する。仮データは使わない。
/// FAB（S02）とヘッダーのボタンは `AppRoute` で各画面へつなぐ。
struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var healthKit = HealthKitService()
    @State private var weightSamples: [WeightPoint] = []
    @State private var weekly: WeeklySummary?
    @State private var restRings: [RestRingItem] = []
    /// ホームに出すカード（S24 ダッシュボード設定の表示・並び順）。
    /// 読み込めるまではどのカードも出さない（非表示のカードを見せない）。
    @State private var cardsState: HomeCardsState = .loading
    /// 週間目標・休息を読めなかったとき true（古い値や 0 分を出さず、再試行を案内する）。
    @State private var dashboardFailed = false
    @State private var showFabMenu = false
    @State private var navigator = AppNavigator()
    @State private var didResume = false
    /// 実施中のセッションを読めなかったときの、やり直す操作（nil なら案内を出さない）。
    @State private var retryAction: RetryAction?

    var body: some View {
        NavigationStack(path: $navigator.path) {
            content
                .navigationDestination(for: AppRoute.self) { $0.destination }
                .toolbar(.hidden, for: .navigationBar)
        }
        .environment(navigator)
        .onAppear {
            resumeIfNeeded()
            reloadDashboard()
        }
        // 記録画面からホームへ戻ったら集計を読み直す。
        .onChange(of: navigator.path.count) { _, count in
            if count == 0 { reloadDashboard() }
        }
        // アプリが前面に戻ったとき・日付が変わったときも、「今週」「今日」を基準に読み直す。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshForNewDay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refreshForNewDay()
        }
        .alert("記録を読み込めませんでした", isPresented: Binding(get: { retryAction != nil }, set: { if !$0 { retryAction = nil } })) {
            Button("再試行") {
                let action = retryAction
                retryAction = nil
                switch action {
                case .resume: resume()
                case .fab(let item): open(item)
                case nil: break
                }
            }
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("実施中のトレーニングを確認できませんでした。もう一度お試しください。")
        }
    }

    private enum RetryAction {
        case resume
        case fab(FabMenuItem)
    }

    /// 実施中のセッションの ID（取得の失敗も結果として返す）。
    private func loadActiveSessionId() -> Result<UUID?, Error> {
        Result { try WorkoutStore(context: modelContext).activeSession()?.id }
    }

    private func open(_ item: FabMenuItem) {
        switch item.decide(today: Date(), active: loadActiveSessionId()) {
        case .open(let route): navigator.push(route)
        case .none: break
        case .failed: retryAction = .fab(item)
        }
    }

    private var content: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    ForEach(cardsState.cards, id: \.self) { card in
                        switch card {
                        case .weightGraph: weightCard
                        case .weeklyTime: weeklyGoalCard
                        case .restRings: restRingsCard
                        }
                    }
                    switch cardsState {
                    case .loading:
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    case .failed:
                        HStack {
                            Text("ホームの表示設定を読み込めませんでした")
                                .font(.subheadline)
                                .foregroundStyle(Theme.subtext)
                            Spacer()
                            Button("再試行", action: reloadDashboard)
                                .font(.subheadline.bold())
                                .tint(Theme.primary)
                        }
                        .padding()
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    case .loaded(let cards) where cards.isEmpty:
                        Text("表示するカードがありません。マイページの設定（ホームのダッシュボード設定）で選べます。")
                            .font(.footnote)
                            .foregroundStyle(Theme.subtext)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case .loaded:
                        EmptyView()
                    }
                }
                .padding()
            }
            .background(Theme.background)
            .task {
                // 画面へ戻るたびに呼ばれるが、許可の確認と変更の監視は1回だけ始める（監視の重複を防ぐ）。
                _ = await healthKit.requestAuthorization()
                await reloadWeights()
                healthKit.startObserving {
                    Task { @MainActor in await reloadWeights() }
                }
            }

            // FAB と S02 オーバーレイ
            FabMenu(isOpen: $showFabMenu) { item in
                open(item)
            }
        }
    }

    /// 日付が変わった可能性があるときの読み直し（週間目標・休息・体重グラフの期間）。
    private func refreshForNewDay() {
        reloadDashboard()
        Task { await reloadWeights() }
    }

    /// 体重グラフ（直近30日の日次代表値）をヘルスケアから読み直す。
    private func reloadWeights() async {
        weightSamples = await healthKit.fetchRecentWeightSamples(days: 30)
            .map { WeightPoint(date: $0.date, weightKg: $0.weightKg) }
    }

    /// 週間目標と休息リングを記録から読み直す。失敗したら両方を消して再試行を出す。
    private func reloadDashboard() {
        let store = WorkoutStore(context: modelContext)
        // カードの出し分け。読めなければどのカードも出さず、再試行を案内する。
        cardsState = DashboardRule.homeState(Result { try store.visibleDashboardCards() })
        do {
            let summary = try store.weeklySummary(containing: Date())
            let rings = try store.restRings()
            weekly = summary
            restRings = rings
            dashboardFailed = false
        } catch {
            weekly = nil
            restRings = []
            dashboardFailed = true
        }
    }

    /// 起動時に実施中のセッションがあれば、続きの画面を開く（SPEC.md §5 中断復帰）。
    private func resumeIfNeeded() {
        guard !didResume else { return }
        didResume = true
        resume()
    }

    private func resume() {
        switch ResumeRule.decide(loadActiveSessionId()) {
        case .open(let route): navigator.push(route)
        case .none: break
        case .failed: retryAction = .resume
        }
    }

    // MARK: - ヘッダー

    private var header: some View {
        HStack {
            Text("FIT LOG")
                .font(.title2.bold())
                .foregroundStyle(Theme.primary)
            Spacer()
            // ベル → 通知設定（S23）。本作の決定事項（SPEC.md §3 S01）。
            Button(action: { navigator.push(.notificationSettings) }) {
                Image(systemName: "bell")
                    .foregroundStyle(Theme.primary)
            }
            .accessibilityLabel("通知設定")
            Button(action: { navigator.push(.myPage) }) {
                Image(systemName: "person.circle")
                    .foregroundStyle(Theme.primary)
            }
            .accessibilityLabel("マイページ")
        }
    }

    // MARK: - カード1: 体重グラフ

    private var weightCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("体重")
                .font(.headline)
                .foregroundStyle(Theme.text)
            if let latest = weightSamples.last {
                Text(String(format: "%.1f kg", latest.weightKg))
                    .font(.title.bold())
                    .foregroundStyle(Theme.text)
                Chart(weightSamples) { sample in
                    LineMark(
                        x: .value("日付", sample.date),
                        y: .value("体重", sample.weightKg)
                    )
                    .foregroundStyle(Theme.primary)
                    AreaMark(
                        x: .value("日付", sample.date),
                        y: .value("体重", sample.weightKg)
                    )
                    .foregroundStyle(Theme.primary.opacity(0.12))
                }
                .frame(height: 120)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
            } else {
                Text("記録が存在しません\nカラダ記録のグラフを確認するには記録してみましょう。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.subtext)
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    // MARK: - カード2: 今週のトレーニング目標

    private var weeklyGoalCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("今週のトレーニング目標")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                if let weekly {
                    Text(HomeText.weekRange(weekly))
                        .font(.caption)
                        .foregroundStyle(Theme.subtext)
                }
            }
            if let weekly {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(weekly.totalMinutes)")
                        .font(.title.bold())
                        .foregroundStyle(Theme.text)
                    Text("分")
                        .foregroundStyle(Theme.subtext)
                    if let target = weekly.targetMinutes, target > 0 {
                        Text("/ 目標 \(target)分")
                            .foregroundStyle(Theme.subtext)
                    }
                    Spacer()
                    Text(HomeText.percentLabel(weekly))
                        .font(.subheadline.bold())
                        .foregroundStyle(Theme.accentText)
                }
                // 曜日（日〜土）軸の面グラフ（SPEC.md §3 S01）
                Chart(Array(weekly.minutesByDay.enumerated()), id: \.offset) { entry in
                    AreaMark(
                        x: .value("曜日", Self.weekdayLabels[entry.offset]),
                        y: .value("分", entry.element)
                    )
                    .foregroundStyle(Theme.primary.opacity(0.18))
                    LineMark(
                        x: .value("曜日", Self.weekdayLabels[entry.offset]),
                        y: .value("分", entry.element)
                    )
                    .foregroundStyle(Theme.primary)
                }
                .chartXScale(domain: Self.weekdayLabels)
                .chartXAxis {
                    AxisMarks { _ in
                        AxisValueLabel()
                            .foregroundStyle(Theme.subtext)
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 80)
            } else if dashboardFailed {
                loadFailedRow
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    /// カード内の「読み込めませんでした」と再試行。
    private var loadFailedRow: some View {
        HStack {
            Text("記録を読み込めませんでした")
                .font(.subheadline)
                .foregroundStyle(Theme.subtext)
            Spacer()
            Button("再試行", action: reloadDashboard)
                .font(.subheadline.bold())
                .tint(Theme.primary)
        }
    }

    // MARK: - カード3: 部位ごとの休息期間

    private var restRingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("部位ごとの休息期間")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                Button(action: { navigator.push(.restSettings) }) {
                    Image(systemName: "gearshape")
                        .foregroundStyle(Theme.primary)
                }
                .accessibilityLabel("休息期間設定")
            }
            if dashboardFailed {
                loadFailedRow
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
                ForEach(restRings) { item in
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .stroke(item.state.color.opacity(0.2), lineWidth: 5)
                                .frame(width: 52, height: 52)
                            Circle()
                                .trim(from: 0, to: item.progress)
                                .stroke(item.state.color, lineWidth: 5)
                                .frame(width: 52, height: 52)
                                .rotationEffect(.degrees(-90))
                            Text(item.daysSince == nil ? "—" : "\(Int((item.progress * 100).rounded()))%")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.text)
                        }
                        Text(item.part.displayName)
                            .font(.caption)
                            .foregroundStyle(Theme.text)
                        Text(item.label)
                            .font(.caption2.bold())
                            .foregroundStyle(item.state.textColor)
                    }
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    // MARK: - 表示用

    private static let weekdayLabels = ["日", "月", "火", "水", "木", "金", "土"]
}

#Preview {
    HomeView()
}
