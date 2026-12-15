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

    /// その種目を過去に行った記録を新しい順に（S12）。今のセッション、完了していないセッション、
    /// その種目で完了したセットが1つもない記録（予定に入れただけで行わなかった種目）は除く。
    func recentRecords(exerciseId: UUID, excluding sessionId: UUID) throws -> [RecentRecord] {
        let exercise = try fetchExercise(id: exerciseId)
        var records: [RecentRecord] = []
        for (item, session) in try pastOccurrences(exerciseId: exerciseId, excluding: sessionId) {
            let sets = try fetchSets(of: item)
            guard sets.contains(where: \.isCompleted) else { continue }
            records.append(RecentRecord(session: session, entry: HistoryItem(item: item, exercise: exercise, sets: sets)))
        }
        return records
    }

    /// 前回のメモ（S08。その種目を行った過去の記録で、メモが空でない最新のもの）。
    /// 新しい順に見て、メモのある記録だけセットを読む（全履歴のセットを読まない）。
    func previousMemo(exerciseId: UUID, excluding sessionId: UUID) throws -> (date: Date, memo: String)? {
        for (item, session) in try pastOccurrences(exerciseId: exerciseId, excluding: sessionId) {
            let memo = item.memo.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !memo.isEmpty, try fetchSets(of: item).contains(where: \.isCompleted) else { continue }
            return (Self.sortDate(of: session), memo)
        }
        return nil
    }

    /// その種目が入った、完了したセッションの記録を新しい順に（セットは読まない）。
    private func pastOccurrences(exerciseId: UUID, excluding sessionId: UUID) throws -> [(WorkoutExercise, WorkoutSession)] {
        let items = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == exerciseId }))
        var result: [(WorkoutExercise, WorkoutSession)] = []
        for item in items where item.sessionId != sessionId {
            guard let session = try fetchSession(id: item.sessionId), session.status == .completed else { continue }
            result.append((item, session))
        }
        return result.sorted {
            let left = Self.sortDate(of: $0.1), right = Self.sortDate(of: $1.1)
            return left != right ? left > right : $0.0.order > $1.0.order
        }
    }

    /// 今のセットが入力前の初期状態か（空のセット1つだけ）。そうでなければ置き換え前に確認する（S12）。
    static func isUntouched(_ sets: [WorkoutSet]) -> Bool {
        sets.count <= 1 && sets.allSatisfy(\.isBlank)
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
            try appendCopies(of: usable, to: session.id)
            target = session
        }
        return ok ? target : nil
    }

    /// 選んだ過去の種目を、開いているトレーニング（S08/S09）の末尾へ重量・回数ごとコピーして保存する（2026-12-16 本人要望）。
    /// 完了は外す。記録が見つからない・保存に失敗したら false（追加は取り消す）。
    func copyHistoryAndSave(_ picked: [HistoryItem], toSessionId sessionId: UUID) -> Bool {
        let usable = picked.filter { $0.exercise != nil }
        guard !usable.isEmpty else { return false }
        return performIsolated {
            guard try fetchSession(id: sessionId) != nil else { throw WorkoutStoreError.sessionNotFound }
            try appendCopies(of: usable, to: sessionId)
        }
    }

    /// 過去の種目を、セッションの末尾へ順にコピーする（保存はしない）。
    private func appendCopies(of usable: [HistoryItem], to sessionId: UUID) throws {
        var order = (try fetchExercises(sessionId: sessionId).map(\.order).max() ?? -1) + 1
        for source in usable {
            let item = WorkoutExercise(sessionId: sessionId, exerciseId: source.item.exerciseId,
                                       order: order, restSec: source.item.restSec)
            context.insert(item)
            insertCopies(of: source.sets, into: item)
            order += 1
        }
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

    /// 日付（例: 2026.12.02）。
    static func date(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d.%02d.%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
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
