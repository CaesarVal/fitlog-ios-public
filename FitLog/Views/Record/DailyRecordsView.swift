import SwiftUI
import SwiftData

/// S25 日別記録ビュー（SPEC.md §3 S25【確】。FAB「本日の記録を見る」の先）。
/// 上部に週ストリップ、下に選んだ日の「トレーニング記録」カード（セッションごとに1枚）。
struct DailyRecordsView: View {
    let initialDay: Date
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigator.self) private var navigator
    @State private var selectedDay: Date
    @State private var cards: [DailyCard] = []
    @State private var partsByDay: [Date: [BodyPart]] = [:]
    @State private var loadFailed = false

    init(initialDay: Date) {
        self.initialDay = initialDay
        _selectedDay = State(initialValue: Calendar.current.startOfDay(for: initialDay))
    }

    private var days: [Date] { WeekStrip.days(around: initialDay) }

    var body: some View {
        VStack(spacing: 0) {
            weekStrip
            ScrollView {
                VStack(spacing: 16) {
                    if loadFailed {
                        LoadFailedView(retry: reload)
                    } else if cards.isEmpty {
                        Text("この日の記録はありません")
                            .font(.subheadline)
                            .foregroundStyle(Theme.subtext)
                            .padding(.top, 40)
                    }
                    ForEach(cards) { card in
                        DailyCardView(card: card) { open(card) }
                    }
                }
                .padding()
            }
        }
        .background(Theme.background)
        .navigationTitle(AppRoute.dayTitle(selectedDay, suffix: "の記録"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // 月表示への切替（S14 と同じ表示。段階7で実装）
                Image(systemName: "calendar")
                    .foregroundStyle(Theme.subtext.opacity(0.5))
                    .accessibilityHidden(true)
            }
        }
        .onAppear(perform: reload)
        .onChange(of: selectedDay) { loadCards() }
    }

    // MARK: - 週ストリップ

    private var weekStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(days, id: \.self) { day in
                        dayCell(day).id(day)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
            }
            .background(Theme.card)
            .onAppear { proxy.scrollTo(selectedDay, anchor: .center) }
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let isSelected = Calendar.current.isDate(day, inSameDayAs: selectedDay)
        let weekday = Calendar.current.component(.weekday, from: day)
        // 選んだ日の枠はばねで移る（続けて別の日を押しても、その場から向きを変える）
        return Button { withAnimation(TouchFeel.toggle) { selectedDay = day } } label: {
            VStack(spacing: 4) {
                Text(WeekStrip.weekdayLabel(day))
                    .font(.caption2)
                    .foregroundStyle(weekday == 1 ? BodyPart.chest.textColor : weekday == 7 ? BodyPart.cardio.textColor : Theme.subtext)
                Text("\(Calendar.current.component(.day, from: day))")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.text)
                HStack(spacing: 2) {
                    ForEach(partsByDay[day] ?? [], id: \.self) { part in
                        Circle().fill(part.color).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 6)
            }
            .frame(width: 44, height: 64)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? Theme.primary : .clear, lineWidth: 2))
        }
        .buttonStyle(.pressable(scale: 0.92))
        .accessibilityLabel(AppRoute.dayTitle(day, suffix: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 読み込み

    /// 読み込みに失敗したら、空や 0 kg を出さずにエラーと再試行を表示する。
    private func reload() {
        let store = WorkoutStore(context: modelContext)
        do {
            var map: [Date: [BodyPart]] = [:]
            for day in days {
                let parts = try store.bodyParts(on: day)
                if !parts.isEmpty { map[day] = parts }
            }
            partsByDay = map
            loadFailed = false
            loadCards()
        } catch {
            // 古いドットやカードを残さない
            partsByDay = [:]
            cards = []
            loadFailed = true
        }
    }

    private func loadCards() {
        let store = WorkoutStore(context: modelContext)
        do {
            cards = try store.recordedSessions(on: selectedDay).map { session in
                DailyCard(session: session, summary: try store.summary(of: session))
            }
            loadFailed = false
        } catch {
            cards = []
            loadFailed = true
        }
    }

    /// カードの ＞。終了したセッションは S13、まだのものは編集・実施中の画面へ。
    private func open(_ card: DailyCard) {
        if card.session.status == .completed {
            navigator.push(.sessionDetail(sessionId: card.session.id))
        } else {
            navigator.push(.workout(sessionId: card.session.id))
        }
    }
}

/// S25 のカード1枚分。
struct DailyCard: Identifiable {
    var id: UUID { session.id }
    let session: WorkoutSession
    let summary: SessionSummary
}

/// 「トレーニング記録」カード。サマリー3列、全体ボリューム、種目とセット行（1RM 付き）。
private struct DailyCardView: View {
    let card: DailyCard
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onOpen) {
                HStack {
                    Text("トレーニング記録")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Text(DailyText.statusLabel(card.session.status))
                        .font(.caption.bold())
                        .foregroundStyle(card.session.status == .completed ? Theme.subtext : Theme.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .overlay(Capsule().stroke(card.session.status == .completed ? Theme.subtext : Theme.primary))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Theme.subtext)
                }
            }
            .buttonStyle(.pressable(scale: 0.98))
            .accessibilityLabel("トレーニング記録の詳細を開く")

            HStack {
                stat("時間", "\(card.session.durationMinutes) m")
                stat("種目数", "\(card.summary.exercises.count) 個")
                stat("消費カロリー", "\(SessionText.grouped(card.summary.totalKcal)) kcal")
            }
            HStack {
                Text("全体ボリューム")
                    .font(.subheadline)
                    .foregroundStyle(Theme.subtext)
                Spacer()
                Text("\(SessionText.grouped(card.summary.totalVolumeKg)) kg")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.text)
            }
            Divider()
            ForEach(card.summary.exercises) { item in
                exerciseRows(item)
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Theme.subtext)
            Text(value).font(.headline).foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func exerciseRows(_ item: ExerciseSummary) -> some View {
        let type = item.exercise?.recordType ?? .weightReps
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let exercise = item.exercise {
                    Text(exercise.category.tagCharacter)
                        .font(.caption.bold())
                        .foregroundStyle(exercise.category.textColor)
                        .frame(width: 22, height: 22)
                        .background(exercise.category.color.opacity(Theme.tagBackgroundOpacity), in: RoundedRectangle(cornerRadius: 6))
                }
                Text(item.exercise?.name ?? "（不明な種目）")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.text)
                Spacer()
                if type == .weightReps {
                    Text("総VOL \(SessionText.grouped(item.volumeKg)) kg")
                        .font(.caption)
                        .foregroundStyle(Theme.subtext)
                }
            }
            ForEach(Array(item.sets.enumerated()), id: \.element.id) { index, set in
                HStack {
                    ForEach(SessionText.cells(for: set, number: index + 1, recordType: type), id: \.self) { cell in
                        Text(cell).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if type == .weightReps {
                        // セットごとの推定1RM（グレー）
                        Text(DailyText.oneRM(set))
                            .foregroundStyle(Theme.subtext)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.text)
            }
        }
    }
}

/// 週ストリップの日付（日曜始まり）。
enum WeekStrip {
    /// 指定日を含む週と、その前の3週・後の1週（計5週・35日）。
    static func days(around day: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: Calculations.startOfWeek(for: day))
        guard let first = calendar.date(byAdding: .day, value: -21, to: start) else { return [] }
        return (0..<35).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    static func weekdayLabel(_ day: Date, calendar: Calendar = .current) -> String {
        ["日", "月", "火", "水", "木", "金", "土"][calendar.component(.weekday, from: day) - 1]
    }
}

/// 読み込みに失敗したときの表示（S13・S25）。
struct LoadFailedView: View {
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title)
                .foregroundStyle(Theme.subtext)
            Text("記録を読み込めませんでした")
                .font(.headline)
                .foregroundStyle(Theme.text)
            Button("再試行", action: retry)
                .buttonStyle(.borderedProminent)
                .tint(Theme.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }
}

/// S25 の表示文字列。
enum DailyText {
    /// カードの状態表示。
    static func statusLabel(_ status: SessionStatus) -> String {
        switch status {
        case .planned: return "予定"
        case .inProgress: return "実施中"
        case .completed: return "完了"
        }
    }

    /// 「1RM:11.25kg」。小数は第2位まで（9kg×10回 → 11.25）。
    static func oneRM(_ set: WorkoutSet) -> String {
        "1RM:\(NumberText.trimmed(set.estimated1RMKg, fractionDigits: 2))kg"
    }
}
