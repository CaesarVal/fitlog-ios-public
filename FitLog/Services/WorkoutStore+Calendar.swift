import Foundation
import SwiftData

/// S14 記録リストの種目1行（完了セットのある種目だけ）。
struct CalendarExerciseRow: Identifiable {
    var id: UUID { item.id }
    let item: WorkoutExercise
    /// 種目マスタ。消えていれば nil（部位フィルタ中は出さない）。
    let exercise: Exercise?
    /// 完了したセット（並び順）。
    let sets: [WorkoutSet]

    var part: BodyPart? { exercise?.category }
    /// 右側の要約（例: 26kg x 10 4 1040kg）。
    var summary: String { CalendarText.rowSummary(sets: sets, recordType: exercise?.recordType) }
}

/// S14 記録リストのトレーニング1回分。
struct CalendarSessionEntry: Identifiable {
    var id: UUID { session.id }
    let session: WorkoutSession
    let rows: [CalendarExerciseRow]

    /// 見出しの時刻（開始していれば開始時刻）。
    var time: Date { WorkoutStore.sortDate(of: session) }
}

/// S14 の1日分（その日の完了したトレーニング。時刻順）。
struct CalendarDay: Identifiable {
    var id: Date { day }
    /// その日の0時。
    let day: Date
    let sessions: [CalendarSessionEntry]

    /// その日に鍛えた部位（部位の定義順、重複なし）。カレンダーのドットに使う。
    var bodyParts: [BodyPart] {
        let parts = Set(sessions.flatMap(\.rows).compactMap(\.part))
        return BodyPart.allCases.filter(parts.contains)
    }
}

/// S14 の月サマリー。
struct CalendarSummary: Equatable {
    /// 実施日（記録のある日数）。
    let days: Int
    /// 種目数（記録リストの種目行の数。S25 の種目数と同じ数え方）。
    let exercises: Int
    /// 実施時間（記録のあるトレーニングの時間の合計、分）。
    let minutes: Int
}

/// S14 カレンダー（タブ）の1か月分（SPEC.md §3 S14）。
struct CalendarMonth {
    /// その月の1日0時。
    let month: Date
    /// 記録のある日（新しい順。記録リストの並び）。
    let days: [CalendarDay]

    var summary: CalendarSummary {
        let sessions = days.flatMap(\.sessions)
        return CalendarSummary(days: days.count,
                               exercises: sessions.reduce(0) { $0 + $1.rows.count },
                               minutes: sessions.reduce(0) { $0 + $1.session.durationMinutes })
    }

    /// 日（0時）ごとの部位ドット。
    var bodyPartsByDay: [Date: [BodyPart]] {
        Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0.bodyParts) })
    }
}

extension WorkoutStore {

    /// その月（date を含む月）の記録。完了したトレーニングのうち、完了セットのある種目だけを数える。
    /// 部位フィルタ（part）を指定したら、その部位の種目だけにし、ドット・記録リスト・月サマリーをすべて絞り込む
    /// （実施時間は、その部位の種目を含むトレーニングの時間）。トレーニングの日はセッションの記録日（S25 と同じ）。
    func calendarMonth(containing date: Date, part: BodyPart? = nil, calendar: Calendar = .current) throws -> CalendarMonth {
        let month = CalendarText.monthStart(of: date, calendar: calendar)
        guard let next = calendar.date(byAdding: .month, value: 1, to: month) else {
            return CalendarMonth(month: month, days: [])
        }
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.date >= month && $0.date < next }
        ))
            .filter { $0.status == .completed }
            .sorted { Self.sortDate(of: $0) < Self.sortDate(of: $1) }

        var byDay: [Date: [CalendarSessionEntry]] = [:]
        for session in sessions {
            var rows: [CalendarExerciseRow] = []
            for item in try fetchExercises(sessionId: session.id) {
                let done = try fetchSets(of: item).filter(\.isCompleted)
                guard !done.isEmpty else { continue }
                let master = try fetchExercise(id: item.exerciseId)
                if let part, master?.category != part { continue }
                rows.append(CalendarExerciseRow(item: item, exercise: master, sets: done))
            }
            guard !rows.isEmpty else { continue }
            byDay[calendar.startOfDay(for: session.date), default: []].append(CalendarSessionEntry(session: session, rows: rows))
        }
        let days = byDay.map { CalendarDay(day: $0.key, sessions: $0.value) }.sorted { $0.day > $1.day }
        return CalendarMonth(month: month, days: days)
    }
}

/// S14 の表示文字列とカレンダーの並び。
enum CalendarText {
    /// その月の1日0時。
    static func monthStart(of date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? calendar.startOfDay(for: date)
    }

    /// 前月・翌月（value か月ずらした月の1日）。
    static func shift(_ month: Date, by value: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .month, value: value, to: monthStart(of: month, calendar: calendar)) ?? month
    }

    /// 見出し（例: 2026年12月）。
    static func monthTitle(_ month: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month], from: month)
        return "\(c.year ?? 0)年\(c.month ?? 0)月"
    }

    /// 日曜始まりのマス（先頭の空白は nil）。
    static func gridDays(of month: Date, calendar: Calendar = .current) -> [Date?] {
        let first = monthStart(of: month, calendar: calendar)
        guard let range = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let weekday = calendar.component(.weekday, from: first)   // 1 = 日曜
        var days: [Date?] = Array(repeating: nil, count: weekday - 1)
        for offset in 0..<range.count {
            days.append(calendar.date(byAdding: .day, value: offset, to: first))
        }
        return days
    }

    /// 記録リストの日付見出し（例: 2026年 12月 3日（木））。
    static func dayHeading(_ day: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
        let weekdays = ["日", "月", "火", "水", "木", "金", "土"]
        return "\(c.year ?? 0)年 \(c.month ?? 0)月 \(c.day ?? 0)日（\(weekdays[((c.weekday ?? 1) - 1) % 7])）"
    }

    /// 時刻（例: 16:59）。
    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// 実施時間（例: 2 h 40 m、40 m）。
    static func duration(minutes: Int) -> String {
        let value = max(0, minutes)
        return value >= 60 ? "\(value / 60) h \(value % 60) m" : "\(value) m"
    }

    /// 種目行の要約（完了セットから）。
    /// - 筋トレ: 代表重量kg x 回数 セット数 総ボリュームkg。代表は最も重いセット（同じ重量なら回数が多い方。本人決定）
    /// - 有酸素（時間／kcal）: 合計時間 セット数 合計kcal（本人決定）
    /// - 時間のみ: 合計時間 セット数／回数のみ: 最も多い回数 セット数
    static func rowSummary(sets: [WorkoutSet], recordType: RecordType?) -> String {
        let count = sets.count
        switch recordType ?? .weightReps {
        case .weightReps:
            guard let top = sets.max(by: { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) }) else { return "" }
            let volume = Calculations.exerciseVolume(sets: sets.map { ($0.weightKg, $0.reps, $0.isCompleted) })
            return "\(Calculations.formatKg(top.weightKg))kg x \(top.reps) \(count) \(Calculations.formatKg(volume))kg"
        case .timeKcal:
            let seconds = sets.reduce(0) { $0 + $1.durationSec }
            let kcal = sets.reduce(0) { $0 + $1.kcal }
            return "\(TimeFormat.hoursMinutesSeconds(seconds)) \(count)セット \(NumberText.trimmed(kcal, fractionDigits: 0))kcal"
        case .timeOnly:
            let seconds = sets.reduce(0) { $0 + $1.durationSec }
            return "\(TimeFormat.hoursMinutesSeconds(seconds)) \(count)セット"
        case .repsOnly:
            return "\(sets.map(\.reps).max() ?? 0)回 \(count)セット"
        }
    }
}

/// カレンダーのマスに並べる部位ドット（SPEC.md §3 S14）。
/// 1行に最大5つまで並べて折り返すので、10部位でも2行に収まり、狭い端末でもその日のマスの中に入る
/// （隣の日と重ならず、ドットの数と色を日ごとに見分けられる）。
enum CalendarDotLayout {
    static let perRow = 5
    static let dotSize: CGFloat = 4
    static let spacing: CGFloat = 1.5
    /// 最も狭い想定の1マスの幅（幅320ptの端末で、画面と枠の余白・列の間を除いた7列の1つ分）。
    static let narrowestCellWidth: CGFloat = 29

    /// 行に分ける（部位の並び順はそのまま）。
    static func rows(_ parts: [BodyPart]) -> [[BodyPart]] {
        stride(from: 0, to: parts.count, by: perRow).map { Array(parts[$0..<min($0 + perRow, parts.count)]) }
    }

    /// count 個並べた1行の幅。
    static func rowWidth(count: Int) -> CGFloat {
        count <= 0 ? 0 : CGFloat(count) * dotSize + CGFloat(count - 1) * spacing
    }

    /// rows 行の高さ。
    static func height(rows: Int) -> CGFloat {
        rows <= 0 ? 0 : CGFloat(rows) * dotSize + CGFloat(rows - 1) * spacing
    }

    /// ドット欄の高さ（全10部位の行数ぶんを常に確保し、マスの高さを日によって変えない）。
    static var areaHeight: CGFloat { height(rows: rows(BodyPart.allCases).count) }
}

/// 暦の上の年月（時刻を持たない）。タイムゾーンが変わっても「2026年12月」のまま。
struct YearMonth: Equatable, Hashable {
    let year: Int
    /// 1〜12。
    let month: Int

    init(year: Int, month: Int) {
        // 13月→翌年1月、0月→前年12月のように正規化する
        let index = year * 12 + (month - 1)
        self.year = Int((Double(index) / 12).rounded(.down))
        self.month = index - self.year * 12 + 1
    }

    /// date がその暦で属する年月。
    init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1)
    }

    /// value か月ずらした年月（年をまたぐ）。
    func shifted(by value: Int) -> YearMonth { YearMonth(year: year, month: month + value) }

    /// その暦（現地のタイムゾーン）での1日0時。月の範囲と表示はこれから作る。
    func start(in calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? Date(timeIntervalSince1970: 0)
    }

    /// 見出し（例: 2026年12月）。暦によらない。
    var title: String { "\(year)年\(month)月" }
}

/// S14 の画面の状態（見ている年月・部位フィルタ・今日）。
/// 見ている月と今日は「暦の上の年月日」で持つので、タイムゾーンが変わっても前月へずれない。
/// 月の範囲・カレンダーのマス・今日の強調は、そのときの現地の暦で作り直す。
/// 日付が変わったときは今日だけを更新し、見ている年月とフィルタはそのまま残す。
struct CalendarViewState: Equatable {
    var month: YearMonth
    var part: BodyPart?
    /// 今日（年・月・日）。強調表示に使う。
    private(set) var today: DateComponents

    init(now: Date = Date(), calendar: Calendar = .current) {
        month = YearMonth(now, calendar: calendar)
        part = nil
        today = Self.day(of: now, calendar: calendar)
    }

    /// 見ている月の1日0時（現地の暦で）。記録の集計とマスに使う。
    func monthStart(in calendar: Calendar = .current) -> Date { month.start(in: calendar) }

    /// 今日を現地の暦で確かめ直し、変わっていれば更新して true（日付・タイムゾーンが変わったとき）。
    @discardableResult
    mutating func refreshToday(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let day = Self.day(of: now, calendar: calendar)
        guard day != today else { return false }
        today = day
        return true
    }

    /// day がその暦で今日か。
    func isToday(_ day: Date, calendar: Calendar = .current) -> Bool {
        Self.day(of: day, calendar: calendar) == today
    }

    private static func day(of date: Date, calendar: Calendar) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: date)
    }
}
