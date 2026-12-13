import SwiftUI
import SwiftData

/// S14 カレンダー（タブ）（SPEC.md §3 S14【確】）。
/// 月の見出し（＜ ○○○○年○月 ＞）、部位フィルタ、月サマリー、日曜始まりのカレンダー（実施日に部位ドット）、
/// 日付の新しい順の記録リスト、右下の FAB（S02 と同じ3項目）。
/// 部位フィルタはドット・記録リスト・月サマリーをすべて絞り込む（本人決定）。
struct CalendarView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigator = AppNavigator()
    /// 見ている月・部位フィルタ・今日。日付が変わっても月とフィルタはそのまま。
    @State private var state = CalendarViewState()
    @State private var data: CalendarMonth?
    @State private var loadFailed = false
    @State private var showFabMenu = false
    @State private var fabRetry: FabMenuItem?

    private let weekdays = ["日", "月", "火", "水", "木", "金", "土"]

    var body: some View {
        NavigationStack(path: $navigator.path) {
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        monthHeader
                        partFilter
                        if loadFailed {
                            LoadFailedView(retry: reload)
                        } else {
                            monthSummary
                            calendarGrid
                            recordList
                        }
                    }
                    .padding()
                    .padding(.bottom, 72)
                }
                .background(Theme.background)
                FabMenu(isOpen: $showFabMenu) { open($0) }
            }
            .navigationTitle("カレンダー")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: AppRoute.self) { $0.destination }
        }
        .environment(navigator)
        .onAppear(perform: reload)
        .onChange(of: state.month) { _, _ in reload() }
        .onChange(of: state.part) { _, _ in reload() }
        .onChange(of: navigator.path.count) { _, count in
            if count == 0 { reload() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { dayMayHaveChanged() }
        }
        // 前面のまま日付が変わったとき（午前0時・時刻やタイムゾーンの変更）も、今日の強調を更新する
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            dayMayHaveChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            dayMayHaveChanged()
        }
        // タイムゾーンが変わったとき：見ている年月とフィルタはそのまま、新しい現地の暦で月の範囲・今日・データを作り直す
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: RunLoop.main)) { _ in
            NSTimeZone.resetSystemTimeZone()   // Calendar.current が新しいタイムゾーンを使うように
            dayMayHaveChanged()
        }
        .alert("記録を読み込めませんでした", isPresented: Binding(
            get: { fabRetry != nil }, set: { if !$0 { fabRetry = nil } })) {
            Button("再試行") {
                if let item = fabRetry { fabRetry = nil; open(item) }
            }
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("実施中のトレーニングを確認できませんでした。もう一度お試しください。")
        }
    }

    // MARK: - 見出し・フィルタ・サマリー

    private var monthHeader: some View {
        HStack {
            Button { state.month = state.month.shifted(by: -1) } label: {
                Image(systemName: "chevron.left").foregroundStyle(Theme.primary)
            }
            .accessibilityLabel("前の月")
            Spacer()
            Text(state.month.title)
                .font(.headline)
                .foregroundStyle(Theme.text)
            Spacer()
            Button { state.month = state.month.shifted(by: 1) } label: {
                Image(systemName: "chevron.right").foregroundStyle(Theme.primary)
            }
            .accessibilityLabel("次の月")
        }
    }

    private var partFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全て", color: nil, isSelected: state.part == nil) { state.part = nil }
                ForEach(BodyPart.allCases, id: \.self) { part in
                    chip(title: part.displayName, color: part.color, isSelected: state.part == part) { state.part = part }
                }
            }
        }
    }

    private func chip(title: String, color: Color?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(title)
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? Theme.primary : Theme.card, in: Capsule())
            .foregroundStyle(isSelected ? Theme.onPrimary : Theme.text)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var monthSummary: some View {
        let summary = data?.summary ?? CalendarSummary(days: 0, exercises: 0, minutes: 0)
        return HStack(spacing: 0) {
            summaryItem(value: "\(summary.days)", unit: "days", label: "実施日")
            Divider().padding(.vertical, 4)
            summaryItem(value: "\(summary.exercises)", unit: "個", label: "種目数")
            Divider().padding(.vertical, 4)
            summaryItem(value: CalendarText.duration(minutes: summary.minutes), unit: "", label: "実施時間")
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func summaryItem(value: String, unit: String, label: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.title3.bold()).foregroundStyle(Theme.text)
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(Theme.subtext) }
            }
            Text(label).font(.caption).foregroundStyle(Theme.subtext)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - カレンダー

    private var calendarGrid: some View {
        let dots = data?.bodyPartsByDay ?? [:]
        let calendar = Calendar.current
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
            ForEach(weekdays.indices, id: \.self) { index in
                Text(weekdays[index])
                    .font(.caption.bold())
                    .foregroundStyle(index == 0 ? .red : index == 6 ? .blue : Theme.subtext)
            }
            ForEach(Array(CalendarText.gridDays(of: state.monthStart()).enumerated()), id: \.offset) { _, day in
                if let day {
                    let isToday = state.isToday(day)
                    let parts = dots[calendar.startOfDay(for: day)] ?? []
                    VStack(spacing: 2) {
                        Text("\(calendar.component(.day, from: day))")
                            .font(.subheadline)
                            .fontWeight(isToday ? .bold : .regular)
                            .foregroundStyle(isToday ? Theme.primary : Theme.text)
                        // 1行に最大5つで折り返し、その日のマスの中に収める（10部位でも2行）
                        VStack(spacing: CalendarDotLayout.spacing) {
                            ForEach(Array(CalendarDotLayout.rows(parts).enumerated()), id: \.offset) { _, row in
                                HStack(spacing: CalendarDotLayout.spacing) {
                                    ForEach(row, id: \.self) { part in
                                        Circle().fill(part.color)
                                            .frame(width: CalendarDotLayout.dotSize, height: CalendarDotLayout.dotSize)
                                    }
                                }
                            }
                        }
                        .frame(height: CalendarDotLayout.areaHeight, alignment: .top)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .clipped()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(calendar.component(.day, from: day))日" +
                                        (parts.isEmpty ? "" : "、" + parts.map(\.displayName).joined(separator: "・")))
                } else {
                    Color.clear.frame(height: 48)
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 記録リスト

    @ViewBuilder
    private var recordList: some View {
        if let data, !data.days.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(data.days) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(CalendarText.dayHeading(day.day))
                            .font(.subheadline.bold())
                            .foregroundStyle(Theme.text)
                        ForEach(day.sessions) { entry in
                            sessionCard(entry)
                        }
                    }
                }
            }
        } else if data != nil {
            Text(state.part == nil ? "この月の記録はありません" : "この月の\(state.part!.displayName)の記録はありません")
                .font(.subheadline)
                .foregroundStyle(Theme.subtext)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        }
    }

    private func sessionCard(_ entry: CalendarSessionEntry) -> some View {
        Button { navigator.push(.sessionDetail(sessionId: entry.id)) } label: {
            HStack(spacing: 10) {
                // 左端の青い縦バー
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.restResting)
                    .frame(width: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text("トレーニング記録 \(CalendarText.time(entry.time))")
                        .font(.caption.bold())
                        .foregroundStyle(Theme.subtext)
                    ForEach(entry.rows) { row in
                        HStack(spacing: 6) {
                            Circle().fill(row.part?.color ?? Theme.subtext).frame(width: 8, height: 8)
                            Text(row.exercise?.name ?? "（不明な種目）")
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(row.summary)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.subtext)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityHint("記録詳細を開きます")
    }

    // MARK: - 読み込み・FAB

    /// 日付・タイムゾーンが変わっていれば今日を更新して読み直す（見ている年月とフィルタはそのまま。
    /// 月の範囲とマスは、その時点の現地の暦で作り直す）。
    private func dayMayHaveChanged() {
        state.refreshToday()
        reload()
    }

    private func reload() {
        do {
            data = try WorkoutStore(context: modelContext).calendarMonth(containing: state.monthStart(), part: state.part)
            loadFailed = false
        } catch {
            data = nil
            loadFailed = true
        }
    }

    /// FAB（S02 と同じ3項目）。行き先の決め方はホームと同じ。
    private func open(_ item: FabMenuItem) {
        let active = Result { try WorkoutStore(context: modelContext).activeSession()?.id }
        switch item.decide(today: Date(), active: active) {
        case .open(let route): navigator.push(route)
        case .none: break
        case .failed: fabRetry = item
        }
    }
}

#Preview {
    CalendarView()
        .modelContainer(for: [Exercise.self, WorkoutSession.self, WorkoutExercise.self, WorkoutSet.self], inMemory: true)
}
