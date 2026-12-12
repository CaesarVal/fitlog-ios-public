import SwiftUI
import Charts
import SwiftData

/// 体重グラフ用の1点。
struct WeightPoint: Identifiable {
    var id: Date { date }
    let date: Date
    let weightKg: Double
}

/// 部位ごとの休息リング用の1項目。
struct RestRingItem: Identifiable {
    var id: BodyPart { part }
    let part: BodyPart
    let daysSince: Int?
}

/// ホーム（SPEC.md §3 S01）。カード3枚＋FAB。
/// 体重・週間目標・休息は仮データでレイアウトを再現している。実データ接続は段階4で行う。
/// FAB（S02）とヘッダーのボタンは `AppRoute` で各画面へつなぐ。
struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @StateObject private var healthKit = HealthKitService()
    @State private var weightSamples: [WeightPoint] = Self.placeholderWeights
    @State private var showFabMenu = false
    @State private var navigator = AppNavigator()
    @State private var didResume = false
    /// 実施中のセッションを読めなかったときの、やり直す操作（nil なら案内を出さない）。
    @State private var retryAction: RetryAction?

    // プレースホルダー: 週間目標（Phase 2 で GoalSettings / WorkoutSession と接続する）
    private let weeklyTargetMinutes = 180
    private let weeklyDoneMinutes = 125
    private let weeklyMinutesByDay = [20, 0, 45, 0, 60, 0, 0] // 日〜土

    // プレースホルダー: 部位ごとの休息（Phase 2 で最終セッション日から計算する）
    private let restRings: [RestRingItem] = [
        RestRingItem(part: .chest, daysSince: 1),
        RestRingItem(part: .back, daysSince: 0),
        RestRingItem(part: .shoulder, daysSince: 6),
        RestRingItem(part: .biceps, daysSince: 6),
        RestRingItem(part: .triceps, daysSince: 6),
        RestRingItem(part: .legs, daysSince: 0),
        RestRingItem(part: .abs, daysSince: 94),
    ]

    var body: some View {
        NavigationStack(path: $navigator.path) {
            content
                .navigationDestination(for: AppRoute.self) { $0.destination }
                .toolbar(.hidden, for: .navigationBar)
        }
        .environment(navigator)
        .onAppear(perform: resumeIfNeeded)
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
                    weightCard
                    weeklyGoalCard
                    restRingsCard
                }
                .padding()
            }
            .background(Theme.background)
            .task {
                _ = await healthKit.requestAuthorization()
                weightSamples = await healthKit.fetchRecentWeightSamples(days: 30)
                    .map { WeightPoint(date: $0.date, weightKg: $0.weightKg) }
                if weightSamples.isEmpty { weightSamples = Self.placeholderWeights }
                healthKit.startObserving {
                    Task {
                        weightSamples = await healthKit.fetchRecentWeightSamples(days: 30)
                            .map { WeightPoint(date: $0.date, weightKg: $0.weightKg) }
                    }
                }
            }

            // FAB と S02 オーバーレイ
            FabMenu(isOpen: $showFabMenu) { item in
                open(item)
            }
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
                Text("11/29〜12/5")
                    .font(.caption)
                    .foregroundStyle(Theme.subtext)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(weeklyDoneMinutes)")
                    .font(.title.bold())
                    .foregroundStyle(Theme.text)
                Text("分")
                    .foregroundStyle(Theme.subtext)
                Text("/ 目標 \(weeklyTargetMinutes)分")
                    .foregroundStyle(Theme.subtext)
                Spacer()
                Text("目標の \(weeklyPercent)%")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.accent)
            }
            // 曜日別（日〜土）の棒グラフ
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(weeklyMinutesByDay.indices, id: \.self) { index in
                    let minutes = weeklyMinutesByDay[index]
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(minutes > 0 ? Theme.primary : Theme.accent.opacity(0.3))
                            .frame(height: max(4, CGFloat(minutes)))
                        Text(Self.weekdayLabels[index])
                            .font(.caption2)
                            .foregroundStyle(Theme.subtext)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 64)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    private var weeklyPercent: Int {
        guard weeklyTargetMinutes > 0 else { return 0 }
        return weeklyDoneMinutes * 100 / weeklyTargetMinutes
    }

    // MARK: - カード3: 部位ごとの休息期間

    private var restRingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("部位ごとの休息期間")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                Button(action: {}) {
                    Image(systemName: "gearshape")
                        .foregroundStyle(Theme.primary)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
                ForEach(restRings) { item in
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .stroke(item.part.color.opacity(0.2), lineWidth: 5)
                                .frame(width: 52, height: 52)
                            Circle()
                                .trim(from: 0, to: restProgress(for: item))
                                .stroke(item.part.color, lineWidth: 5)
                                .frame(width: 52, height: 52)
                                .rotationEffect(.degrees(-90))
                            Text(item.daysSince.map { $0 == 0 ? "今日" : "\($0)日" } ?? "—")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.text)
                        }
                        Text(item.part.displayName)
                            .font(.caption)
                            .foregroundStyle(Theme.text)
                        Text(restLabel(for: item))
                            .font(.caption2)
                            .foregroundStyle(Theme.subtext)
                    }
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    private func restProgress(for item: RestRingItem) -> CGFloat {
        guard let days = item.daysSince else { return 0 }
        // 休息期間の目安は1日（S21 の初期値）。経過日数が1日に達したら満了。
        return min(1, CGFloat(days + 1) / 2)
    }

    private func restLabel(for item: RestRingItem) -> String {
        guard let days = item.daysSince else { return "記録なし" }
        return days == 0 ? "今日" : "超過\(days)日"
    }

    // MARK: - プレースホルダー

    private static let weekdayLabels = ["日", "月", "火", "水", "木", "金", "土"]

    private static var placeholderWeights: [WeightPoint] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<14).map { offset in
            let date = calendar.date(byAdding: .day, value: -13 + offset, to: today) ?? today
            return WeightPoint(date: date, weightKg: 72.4 + Double(offset % 3) * 0.2 - Double(offset) * 0.05)
        }
    }
}

#Preview {
    HomeView()
}
