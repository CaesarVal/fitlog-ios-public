import SwiftUI
import SwiftData

/// S03 カラダ記録（SPEC.md §3 S03。FAB「カラダを記録」の先）。
/// アプリ内では入力せず、ヘルスケアに記録された値を日ごとに表示・共有する。
/// フェーズ（ダイエット／バルクアップ）だけはアプリ側で日付に紐付けて保存する。
struct BodyRecordView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @StateObject private var healthKit = HealthKitService()
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var record = BodyDay(day: Date(), readings: [])
    @State private var phase: DayPhaseKind?
    @State private var isLoading = true
    @State private var phaseLoadFailed = false
    @State private var saveFailed = false

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                dayPicker
                if isLoading {
                    ProgressView()
                        .padding(.top, 40)
                } else if record.isEmpty {
                    emptyCard
                } else {
                    valuesCard
                }
                phaseCard
                if !record.isEmpty {
                    samplesCard
                }
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("カラダ記録")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: BodyText.shareText(record, phase: phase)) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(record.isEmpty)
                .accessibilityLabel("シェア")
            }
        }
        .task(id: day) { await load() }
        .alert("フェーズを保存できませんでした", isPresented: $saveFailed) {
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
    }

    // MARK: - 読み込み

    private func load() async {
        isLoading = true
        loadPhase()
        _ = await healthKit.requestAuthorization()
        let readings = await healthKit.fetchReadings(on: day)
        record = BodyDay(day: day, readings: readings)
        isLoading = false
    }

    private func loadPhase() {
        do {
            phase = try WorkoutStore(context: modelContext).phase(on: day)
            phaseLoadFailed = false
        } catch {
            phase = nil
            phaseLoadFailed = true
        }
    }

    private func select(_ newPhase: DayPhaseKind?) {
        let previous = phase
        phase = newPhase
        if !WorkoutStore(context: modelContext).setPhaseAndSave(newPhase, on: day) {
            phase = previous
            saveFailed = true
        }
    }

    // MARK: - 日付

    private var dayPicker: some View {
        HStack {
            Button { move(by: -1) } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("前の日")
            Spacer()
            Text(AppRoute.dayTitle(day, suffix: isToday ? "（今日）" : ""))
                .font(.headline)
                .foregroundStyle(Theme.text)
            Spacer()
            Button { move(by: 1) } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(isToday)
            .accessibilityLabel("次の日")
        }
        .tint(Theme.primary)
        .padding(.horizontal, 4)
    }

    private func move(by days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day), next <= Date() else { return }
        day = Calendar.current.startOfDay(for: next)
    }

    // MARK: - カード

    /// その日の代表値（項目ごとの最新サンプル）。
    private var valuesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(BodyMetric.allCases) { metric in
                HStack {
                    Text(metric.title)
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if let reading = record.latest(metric) {
                        Text(metric.format(reading.value))
                            .font(.title3.bold())
                            .foregroundStyle(Theme.text)
                    } else {
                        Text("データなし")
                            .font(.subheadline)
                            .foregroundStyle(Theme.subtext)
                    }
                }
                if metric != BodyMetric.allCases.last { Divider() }
            }
            Text("ヘルスケアに記録された、その日の最新の値です。")
                .font(.caption)
                .foregroundStyle(Theme.subtext)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    /// データがない日の案内（アプリ内の入力欄は出さない）。
    private var emptyCard: some View {
        VStack(spacing: 10) {
            Text("記録が存在しません")
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text("体重などはヘルスケアで記録してください。記録すると、ここに表示されます。")
                .font(.subheadline)
                .foregroundStyle(Theme.subtext)
                .multilineTextAlignment(.center)
            Button("ヘルスケアを開く") {
                if let url = URL(string: "x-apple-health://") { openURL(url) }
            }
            .font(.subheadline.bold())
            .tint(Theme.primary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    /// フェーズ（ダイエット／バルクアップ）。選択中をもう一度押すと解除。
    private var phaseCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("フェーズ")
                .font(.headline)
                .foregroundStyle(Theme.text)
            if phaseLoadFailed {
                HStack {
                    Text("フェーズを読み込めませんでした")
                        .font(.subheadline)
                        .foregroundStyle(Theme.subtext)
                    Spacer()
                    Button("再試行", action: loadPhase)
                        .font(.subheadline.bold())
                        .tint(Theme.primary)
                }
            } else {
                HStack(spacing: 10) {
                    phaseButton(.diet, letter: "D")
                    phaseButton(.bulkup, letter: "B")
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    private func phaseButton(_ kind: DayPhaseKind, letter: String) -> some View {
        let selected = phase == kind
        return Button { select(selected ? nil : kind) } label: {
            HStack(spacing: 6) {
                Text(letter).font(.subheadline.bold())
                Text(kind.displayName).font(.subheadline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .foregroundStyle(selected ? Color.white : Theme.primary)
            .background(selected ? Theme.primary : Theme.background, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// その日の全サンプル（時刻付き）。
    private var samplesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("この日の記録")
                .font(.headline)
                .foregroundStyle(Theme.text)
            ForEach(record.readings) { reading in
                HStack {
                    Text(BodyText.time(reading.date))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.subtext)
                        .frame(width: 52, alignment: .leading)
                    Text(reading.metric.title)
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Text(reading.metric.format(reading.value))
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }
}
