import Foundation
import SwiftData

/// 過去の記録の種目1件（種目マスタとセット付き）。S05・S12 で使う。
struct HistoryItem: Identifiable {
    var id: UUID { item.id }
    let item: WorkoutExercise
    let exercise: Exercise?
    let sets: [WorkoutSet]

    /// 筋トレの完了セットのボリューム（kg）。
    var volumeKg: Double { WorkoutStore.volume(of: sets, recordType: exercise?.recordType) }
    /// 有酸素の完了セットの kcal。
    var kcal: Double { WorkoutStore.kcal(of: sets, recordType: exercise?.recordType) }
}

/// 過去のセッション1件（S05 の行）。
struct HistorySession: Identifiable {
    var id: UUID { session.id }
    let session: WorkoutSession
    let items: [HistoryItem]

    /// 部位タグ（部位の定義順・重複なし）。
    var bodyParts: [BodyPart] {
        let parts = Set(items.compactMap { $0.exercise?.category })
        return BodyPart.allCases.filter(parts.contains)
    }
}

/// S12 の1件（ある種目を過去に行った記録）。
struct RecentRecord: Identifiable {
    var id: UUID { entry.id }
    let session: WorkoutSession
    let entry: HistoryItem
}

extension WorkoutStore {

    // MARK: - 取得

    /// 完了したセッションを新しい順に（S05）。種目のないセッションは出さない。
    func historySessions(excluding sessionId: UUID? = nil, limit: Int = 60) throws -> [HistorySession] {
        // 状態は enum のため述語では絞れない。読み込んでから完了分だけ使う。
        let completed = try context.fetch(FetchDescriptor<WorkoutSession>())
            .filter { $0.status == .completed && $0.id != sessionId }
            .sorted { Self.sortDate(of: $0) > Self.sortDate(of: $1) }
        var result: [HistorySession] = []
        for session in completed {
            let items = try historyItems(sessionId: session.id)
            guard !items.isEmpty else { continue }
            result.append(HistorySession(session: session, items: items))
            if result.count >= limit { break }
        }
        return result
    }

    /// その種目を過去に行った記録を新しい順に（S12）。今のセッションと、完了していないセッションは除く。
    func recentRecords(exerciseId: UUID, excluding sessionId: UUID) throws -> [RecentRecord] {
        let items = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == exerciseId }))
        let exercise = try fetchExercise(id: exerciseId)
        var records: [RecentRecord] = []
        for item in items where item.sessionId != sessionId {
            guard let session = try fetchSession(id: item.sessionId), session.status == .completed else { continue }
            records.append(RecentRecord(session: session, entry: HistoryItem(item: item, exercise: exercise, sets: try fetchSets(of: item))))
        }
        return records.sorted {
            let left = Self.sortDate(of: $0.session), right = Self.sortDate(of: $1.session)
            return left != right ? left > right : $0.entry.item.order > $1.entry.item.order
        }
    }

    /// 前回のメモ（S08。その種目の過去の記録で、メモが空でない最新のもの）。
    func previousMemo(exerciseId: UUID, excluding sessionId: UUID) throws -> (date: Date, memo: String)? {
        let trimmed = { (memo: String) in memo.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let record = try recentRecords(exerciseId: exerciseId, excluding: sessionId)
            .first(where: { !trimmed($0.entry.item.memo).isEmpty }) else { return nil }
        return (Self.sortDate(of: record.session), trimmed(record.entry.item.memo))
    }

    private func historyItems(sessionId: UUID) throws -> [HistoryItem] {
        try fetchExercises(sessionId: sessionId).map { item in
            HistoryItem(item: item, exercise: try fetchExercise(id: item.exerciseId), sets: try fetchSets(of: item))
        }
    }

    // MARK: - 読み込み（コピー）

    /// 選んだ過去の種目を、その日の予定のセッションへ重量・回数ごとコピーして保存する（S05「読み込む」）。
    /// 完了は外す。メモはコピーしない（S08 で前回メモとして見せる）。マスタがなくなった種目は飛ばす。
    /// 失敗したら nil（それまでの入力は保存済みで、この操作だけ取り消す）。
    func copyHistoryAndSave(_ picked: [HistoryItem], on day: Date, calendar: Calendar = .current) -> WorkoutSession? {
        let usable = picked.filter { $0.exercise != nil }
        guard !usable.isEmpty else { return nil }
        var target: WorkoutSession?
        let ok = performIsolated {
            let session = try plannedSession(on: day, calendar: calendar) ?? makeSession(on: day)
            var order = (try fetchExercises(sessionId: session.id).map(\.order).max() ?? -1) + 1
            for source in usable {
                let item = WorkoutExercise(sessionId: session.id, exerciseId: source.item.exerciseId,
                                           order: order, restSec: source.item.restSec)
                context.insert(item)
                insertCopies(of: source.sets, into: item)
                order += 1
            }
            target = session
        }
        return ok ? target : nil
    }

    /// 過去の記録のセットで、今の種目のセットを置き換えて保存する（S12「この記録を読み込む」）。完了は外す。
    func loadRecentAndSave(_ record: RecentRecord, into item: WorkoutExercise) -> Bool {
        performIsolated {
            let current = try fetchSets(of: item)
            for set in current { context.delete(set) }
            insertCopies(of: record.entry.sets, into: item)
        }
    }

    /// セットを新しい ID で写す（完了は外す）。元にセットがなければ空のセットを1つ付ける。
    private func insertCopies(of sets: [WorkoutSet], into item: WorkoutExercise) {
        let sorted = sets.sorted { $0.order < $1.order }
        guard !sorted.isEmpty else {
            context.insert(WorkoutSet(workoutExerciseId: item.id, order: 0))
            return
        }
        for (index, set) in sorted.enumerated() {
            context.insert(WorkoutSet(workoutExerciseId: item.id, order: index, weightKg: set.weightKg,
                                      reps: set.reps, durationSec: set.durationSec, kcal: set.kcal))
        }
    }
}

/// S05・S08・S12 の表示文字列。
enum HistoryText {
    /// 日時（例: 2026.12.02 16:59）。
    static func dateTime(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d.%02d.%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    /// 何日前か（例: 今日／1日前）。
    static func daysAgo(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return days <= 0 ? "今日" : "\(days)日前"
    }

    /// 前回メモの日付（例: 26.11.18（水））。
    static func memoDate(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let weekdays = ["日", "月", "火", "水", "木", "金", "土"]
        let weekday = weekdays[((c.weekday ?? 1) - 1) % 7]
        return String(format: "%02d.%02d.%02d（%@）", (c.year ?? 0) % 100, c.month ?? 0, c.day ?? 0, weekday)
    }

    /// セット1件の明細（例: 55kg 8回 ／ 0:10:00 70 kcal）。
    static func setLine(_ set: WorkoutSet, recordType: RecordType?) -> String {
        switch recordType ?? .weightReps {
        case .weightReps: return "\(Calculations.formatKg(set.weightKg))kg \(set.reps)回"
        case .timeKcal: return "\(TimeFormat.hoursMinutesSeconds(set.durationSec)) \(Int(set.kcal.rounded())) kcal"
        case .timeOnly: return TimeFormat.hoursMinutesSeconds(set.durationSec)
        case .repsOnly: return "\(set.reps)回"
        }
    }
}
