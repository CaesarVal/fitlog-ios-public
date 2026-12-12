import Foundation
import SwiftData

/// ホーム（S01）の「今週のトレーニング目標」カードの中身（SPEC.md §6 週間集計）。
struct WeeklySummary: Equatable {
    /// 週の初日（日曜）。
    let weekStart: Date
    /// 週の最終日（土曜）。
    let weekEnd: Date
    /// 曜日別（日〜土）の合計分数。
    let minutesByDay: [Int]
    /// 目標の分数（マイページで未設定なら nil）。
    let targetMinutes: Int?

    var totalMinutes: Int { minutesByDay.reduce(0, +) }

    /// 目標比（%）。目標が未設定なら nil（画面では「目標の--%」）。
    var percent: Int? {
        guard let target = targetMinutes, target > 0 else { return nil }
        return totalMinutes * 100 / target
    }
}

/// 休息リングの状態（SPEC.md §3 S21、2026-12-12 本人承認で確定）。
enum RestState: Equatable {
    /// 実施したことがない（0%・グレー）
    case noRecord
    /// 最後に完了した日が今日（0日目。0%・グレー）
    case today
    /// 設定日数に達するまで（「あと○日」・青）
    case resting(remaining: Int)
    /// 経過日数がちょうど設定日数（「目標達成」・緑）
    case reached
    /// 設定日数を過ぎた（「超過○日」＝経過日数 − 設定日数・オレンジ）
    case over(days: Int)
}

/// 部位ごとの休息リング用の1項目（S01 カード3、S21 の設定に従う）。
struct RestRingItem: Identifiable, Equatable {
    var id: BodyPart { part }
    let part: BodyPart
    /// 最後に実施した日からの日数（実施したことがなければ nil）。
    let daysSince: Int?
    /// 目標の休息日数（S21。1日以上）。
    let restDays: Int

    /// 最後に完了した日を0日目として、設定日数との比較で決める。
    var state: RestState {
        guard let days = daysSince else { return .noRecord }
        let target = max(1, restDays)
        if days <= 0 { return .today }
        if days < target { return .resting(remaining: target - days) }
        if days == target { return .reached }
        return .over(days: days - target)
    }

    /// リングの進み具合（0〜1）＝ 経過日数 ÷ 設定日数、上限100%。記録なし・今日は0%。
    var progress: Double {
        guard let days = daysSince, days > 0 else { return 0 }
        return min(1, Double(days) / Double(max(1, restDays)))
    }

    /// 「記録なし」「今日」「あと○日」「目標達成」「超過○日」（「回復完了」とは出さない）。
    var label: String {
        switch state {
        case .noRecord: return "記録なし"
        case .today: return "今日"
        case .resting(let remaining): return "あと\(remaining)日"
        case .reached: return "目標達成"
        case .over(let days): return "超過\(days)日"
        }
    }
}

extension WorkoutStore {

    /// 休息期間設定が保存されていないときの初期値（SPEC.md §3 S21: 筋トレ7部位を表示、休息1日、有酸素・重量上げ・他は非表示）。
    static let defaultRestSettings: [(part: BodyPart, restDays: Int, isVisible: Bool)] = [
        (.chest, 1, true), (.back, 1, true), (.shoulder, 1, true), (.biceps, 1, true),
        (.triceps, 1, true), (.legs, 1, true), (.abs, 1, true),
        (.cardio, 1, false), (.weightlifting, 1, false), (.other, 1, false),
    ]

    /// 指定日を含む週（日曜始まり）の集計。完了したセッションの分数を、その記録日の曜日に足す。
    func weeklySummary(containing day: Date, calendar: Calendar = .current) throws -> WeeklySummary {
        var cal = calendar
        cal.firstWeekday = 1   // 日曜始まり
        let start = cal.dateInterval(of: .weekOfYear, for: day)?.start ?? cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 7, to: start) ?? start
        let descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.date >= start && $0.date < end }
        )
        var minutes = Array(repeating: 0, count: 7)
        // 状態は enum のため述語では絞れない。読み込んでから完了分だけ数える。
        for session in try context.fetch(descriptor) where session.status == .completed {
            let offset = cal.dateComponents([.day], from: start, to: cal.startOfDay(for: session.date)).day ?? -1
            guard minutes.indices.contains(offset) else { continue }
            minutes[offset] += session.durationMinutes
        }
        let goal = try context.fetch(FetchDescriptor<GoalSettings>()).first
        return WeeklySummary(
            weekStart: start,
            weekEnd: cal.date(byAdding: .day, value: 6, to: start) ?? start,
            minutesByDay: minutes,
            targetMinutes: goal?.weeklyTargetMinutes
        )
    }

    /// 表示する部位ごとの休息リング（S21 の表示順）。
    /// 最終実施日は、その部位の種目で完了したセットがあるセッションの記録日（S25 のドットと同じ数え方）。
    func restRings(today: Date = Date(), calendar: Calendar = .current) throws -> [RestRingItem] {
        let saved = try context.fetch(FetchDescriptor<BodyPartRestSetting>())
        // 設定画面（S21）と同じ規則で部位を一意にする（重なった行は使わない。元データは消さない）。
        // 足りない部位は、設定画面が補うのと同じ初期値で末尾に並べる。
        let kept = RestSettingsRule.canonical(saved).kept
        let present = Set(kept.map(\.bodyPart))
        let settings: [(part: BodyPart, restDays: Int, isVisible: Bool)] =
            kept.map { ($0.bodyPart, $0.restDays, $0.isVisible) }
            + Self.defaultRestSettings.filter { !present.contains($0.part) }
        let lastDates = try lastTrainedDates()
        return settings.filter(\.isVisible).map { setting in
            RestRingItem(
                part: setting.part,
                daysSince: Calculations.restDaysSince(lastSessionDate: lastDates[setting.part], today: today, calendar: calendar),
                restDays: setting.restDays
            )
        }
    }

    /// 部位ごとの最終実施日（セットを完了した日。完了日時のない以前のデータはセッションの記録日）。
    func lastTrainedDates() throws -> [BodyPart: Date] {
        let completedSets = try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.isCompleted }))
        guard !completedSets.isEmpty else { return [:] }
        let items = Dictionary(try context.fetch(FetchDescriptor<WorkoutExercise>()).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        let sessions = Dictionary(try context.fetch(FetchDescriptor<WorkoutSession>()).map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
        let exercises = Dictionary(try context.fetch(FetchDescriptor<Exercise>()).map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        var result: [BodyPart: Date] = [:]
        for set in completedSets {
            guard let item = items[set.workoutExerciseId],
                  let session = sessions[item.sessionId],
                  let part = exercises[item.exerciseId]?.category else { continue }
            let date = set.completedAt ?? session.date
            if let current = result[part], current >= date { continue }
            result[part] = date
        }
        return result
    }
}

/// ホームの表示文字列。
enum HomeText {
    /// 週の期間（例: 11/29〜12/5）。
    static func weekRange(_ summary: WeeklySummary, calendar: Calendar = .current) -> String {
        func md(_ date: Date) -> String {
            let parts = calendar.dateComponents([.month, .day], from: date)
            return "\(parts.month ?? 0)/\(parts.day ?? 0)"
        }
        return "\(md(summary.weekStart))〜\(md(summary.weekEnd))"
    }

    /// 目標比（例: 目標の69% / 目標の--%）。
    static func percentLabel(_ summary: WeeklySummary) -> String {
        "目標の\(summary.percent.map(String.init) ?? "--")%"
    }
}
