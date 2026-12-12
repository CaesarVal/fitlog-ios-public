import Foundation
import SwiftData

/// ヘルスケアから読む項目（SPEC.md §3 S03）。
enum BodyMetric: String, CaseIterable, Identifiable {
    case weight        // bodyMass
    case bodyFat       // bodyFatPercentage
    case leanBodyMass  // leanBodyMass（筋肉量の代わり）

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weight: return "体重"
        case .bodyFat: return "体脂肪率"
        case .leanBodyMass: return "筋肉量（除脂肪体重）"
        }
    }

    var unit: String {
        switch self {
        case .weight, .leanBodyMass: return "kg"
        case .bodyFat: return "%"
        }
    }

    /// 表示用の値（小数第1位まで）。
    func format(_ value: Double) -> String {
        String(format: "%.1f %@", value, unit)
    }
}

/// ヘルスケアのサンプル1件（体脂肪率は % 単位。例: 18.5）。
struct BodyReading: Equatable, Identifiable {
    /// ヘルスケアのサンプルの UUID（同じ時刻・同じ値のサンプルが複数あっても重ならない）。
    let id: UUID
    let date: Date
    let metric: BodyMetric
    let value: Double

    init(id: UUID = UUID(), date: Date, metric: BodyMetric, value: Double) {
        self.id = id
        self.date = date
        self.metric = metric
        self.value = value
    }
}

/// ある日のカラダ記録。代表値は項目ごとのその日の最新サンプル（SPEC.md §3 S03）。
struct BodyDay: Equatable {
    let day: Date
    /// その日の全サンプル（時刻順）。
    let readings: [BodyReading]

    init(day: Date, readings: [BodyReading], calendar: Calendar = .current) {
        self.day = calendar.startOfDay(for: day)
        self.readings = readings
            .filter { calendar.isDate($0.date, inSameDayAs: day) }
            .sorted { $0.date < $1.date }
    }

    var isEmpty: Bool { readings.isEmpty }

    /// 項目ごとの代表値（その日の最新サンプル）。なければ nil（画面では「データなし」）。
    func latest(_ metric: BodyMetric) -> BodyReading? {
        readings.last { $0.metric == metric }
    }
}

/// S03 の表示文字列。
enum BodyText {
    /// 時刻（例: 7:05）。
    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// 共有用のテキスト（その日の代表値とフェーズ）。
    static func shareText(_ record: BodyDay, phase: DayPhaseKind?, calendar: Calendar = .current) -> String {
        var lines = [AppRoute.dayTitle(record.day, suffix: " カラダ記録", calendar: calendar)]
        for metric in BodyMetric.allCases {
            let value = record.latest(metric).map { metric.format($0.value) } ?? "データなし"
            lines.append("\(metric.title) \(value)")
        }
        if let phase { lines.append("フェーズ \(phase.displayName)") }
        return lines.joined(separator: "\n")
    }
}

extension WorkoutStore {

    /// その日のフェーズ（ダイエット／バルクアップ）。未設定なら nil。
    func phase(on day: Date, calendar: Calendar = .current) throws -> DayPhaseKind? {
        try phaseEntries(on: day, calendar: calendar).first?.phase
    }

    /// その日のフェーズを保存する（nil で解除）。それまでの入力を先に保存し、この操作の保存に失敗したら操作だけを取り消して false。
    @discardableResult
    func setPhaseAndSave(_ phase: DayPhaseKind?, on day: Date, calendar: Calendar = .current) -> Bool {
        performIsolated {
            let entries = try phaseEntries(on: day, calendar: calendar)
            // 同じ日に複数あれば1件にまとめる。
            for extra in entries.dropFirst() { context.delete(extra) }
            switch (phase, entries.first) {
            case let (phase?, entry?): entry.phase = phase
            case let (phase?, nil): context.insert(DayPhase(date: calendar.startOfDay(for: day), phase: phase))
            case let (nil, entry?): context.delete(entry)
            case (nil, nil): break
            }
        }
    }

    private func phaseEntries(on day: Date, calendar: Calendar) throws -> [DayPhase] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let descriptor = FetchDescriptor<DayPhase>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date)]
        )
        return try context.fetch(descriptor)
    }
}

/// S03 の読み込み状態。日付を切り替えたときに、前の日の遅れた応答で上書きしないようにする。
@MainActor
final class BodyRecordModel: ObservableObject {
    enum Status: Equatable {
        case loading
        case loaded(BodyDay)
        case failed
    }

    /// 表示中の日（その日の0時）。
    @Published private(set) var day: Date
    @Published private(set) var status: Status = .loading

    private let calendar: Calendar
    private let fetch: (Date) async throws -> [BodyReading]
    /// 最後に始めた読み込みの番号。古い読み込みの結果は捨てる。
    private var generation = 0

    init(day: Date = Date(), calendar: Calendar = .current, fetch: @escaping (Date) async throws -> [BodyReading]) {
        self.calendar = calendar
        self.day = calendar.startOfDay(for: day)
        self.fetch = fetch
    }

    /// 表示中の日の記録（読み込み済みのときだけ。別の日の記録は返さない）。
    var record: BodyDay? {
        guard case .loaded(let record) = status, calendar.isDate(record.day, inSameDayAs: day) else { return nil }
        return record
    }

    /// 共有してよい記録（表示中の日のもので、空でない）。
    var shareable: BodyDay? {
        guard let record, !record.isEmpty else { return nil }
        return record
    }

    var isToday: Bool { calendar.isDate(day, inSameDayAs: Date()) }

    /// 日を移して読み込む（未来の日へは進まない）。
    func move(by days: Int, now: Date = Date()) async {
        guard let next = calendar.date(byAdding: .day, value: days, to: day),
              calendar.startOfDay(for: next) <= calendar.startOfDay(for: now) else { return }
        await select(day: next)
    }

    func select(day newDay: Date) async {
        day = calendar.startOfDay(for: newDay)
        await reload()
    }

    /// 表示中の日を読み直す（ヘルスケアから戻ったときなど）。
    func reload() async {
        generation += 1
        let mine = generation
        let target = day
        status = .loading
        do {
            let readings = try await fetch(target)
            guard mine == generation else { return }
            status = .loaded(BodyDay(day: target, readings: readings, calendar: calendar))
        } catch {
            guard mine == generation else { return }
            status = .failed
        }
    }
}
