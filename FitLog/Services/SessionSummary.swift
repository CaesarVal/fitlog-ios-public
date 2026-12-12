import Foundation
import SwiftData

/// 記録詳細（S13）や日別記録（S25）に出す、種目1つ分の集計（SPEC.md §6）。
struct ExerciseSummary: Identifiable {
    var id: UUID { workoutExercise.id }
    let workoutExercise: WorkoutExercise
    let exercise: Exercise?
    let sets: [WorkoutSet]
    /// 種目ボリューム = Σ（重量 × 回数、完了セットのみ）。筋トレ以外は 0。
    let volumeKg: Double
    /// 有酸素セットの kcal 合計（完了セットのみ）。有酸素以外は 0。
    let kcal: Double
    /// 同じ種目の前回（このセッションより前に終わったセッション）のボリューム。前回がなければ nil。
    /// 今回のセッションに同じ種目が複数あるときは、最初の1件にだけ入れる（前回比を1回だけ出す）。
    let previousVolumeKg: Double?
    /// 今回のセッションでの同じ種目のボリューム合計（同じ種目が1件ならその種目のボリューム）。
    let sessionVolumeKg: Double

    /// 前回比 = 今回（同じ種目の合計）− 前回（同じ種目の合計）。前回がなければ nil。
    var volumeDiffKg: Double? {
        previousVolumeKg.map { sessionVolumeKg - $0 }
    }
}

/// セッション1回分の集計（SPEC.md §6）。
struct SessionSummary {
    let exercises: [ExerciseSummary]

    /// 全体ボリューム = 全筋トレ種目のボリューム合計。
    var totalVolumeKg: Double { exercises.reduce(0) { $0 + $1.volumeKg } }

    /// 総消費カロリー = 有酸素セットの kcal 合計。筋トレ分は加算しない（METs も使わない）。
    var totalKcal: Double { exercises.reduce(0) { $0 + $1.kcal } }
}

extension WorkoutStore {

    /// セッションを集計する。取得に失敗したら投げる（0 kg や「記録なし」と取り違えないように）。
    func summary(of session: WorkoutSession) throws -> SessionSummary {
        let rows = try fetchExercises(sessionId: session.id).map { item -> (item: WorkoutExercise, master: Exercise?, sets: [WorkoutSet], volume: Double) in
            let master = try fetchExercise(id: item.exerciseId)
            let itemSets = try fetchSets(of: item)
            return (item, master, itemSets, Self.volume(of: itemSets, recordType: master?.recordType))
        }
        // 同じ種目は合算して前回と比べ、前回比は最初の1件にだけ出す。
        var totals: [UUID: Double] = [:]
        for row in rows { totals[row.item.exerciseId, default: 0] += row.volume }
        var compared = Set<UUID>()
        let items = try rows.map { row -> ExerciseSummary in
            let isFirst = compared.insert(row.item.exerciseId).inserted
            return ExerciseSummary(
                workoutExercise: row.item,
                exercise: row.master,
                sets: row.sets,
                volumeKg: row.volume,
                kcal: Self.kcal(of: row.sets, recordType: row.master?.recordType),
                previousVolumeKg: try isFirst ? previousVolume(exerciseId: row.item.exerciseId, before: session) : nil,
                sessionVolumeKg: totals[row.item.exerciseId] ?? row.volume
            )
        }
        return SessionSummary(exercises: items)
    }

    /// 同じ種目の前回のボリューム。前回 = このセッションより前に始まった、終了済みのセッション。
    func previousVolume(exerciseId: UUID, before session: WorkoutSession) throws -> Double? {
        let descriptor = FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == exerciseId })
        let items = try context.fetch(descriptor).filter { $0.sessionId != session.id }
        guard !items.isEmpty else { return nil }
        let reference = Self.sortDate(of: session)
        let candidates: [(date: Date, item: WorkoutExercise)] = try items.compactMap { item in
            guard let owner = try fetchSession(id: item.sessionId), owner.status == .completed else { return nil }
            let date = Self.sortDate(of: owner)
            return date < reference ? (date, item) : nil
        }
        guard let latest = candidates.max(by: { $0.date < $1.date }) else { return nil }
        // 前回のセッションに同じ種目が複数あれば合算する。
        let sameSession = candidates.filter { $0.item.sessionId == latest.item.sessionId }
        let recordType = try fetchExercise(id: exerciseId)?.recordType
        return try sameSession.reduce(0) { total, entry in
            let entrySets = try fetchSets(of: entry.item)
            return total + Self.volume(of: entrySets, recordType: recordType)
        }
    }

    /// 指定日に実施した部位（完了したセットが1つ以上ある種目から。部位の定義順）。
    /// 予定だけの種目や、完了セットのない種目は数えない。S25 の週ストリップや S14 カレンダーのドットに使う。
    func bodyParts(on day: Date, calendar: Calendar = .current) throws -> [BodyPart] {
        var parts = Set<BodyPart>()
        for session in try fetchSessions(on: day, calendar: calendar) {
            for item in try fetchExercises(sessionId: session.id) {
                guard try fetchSets(of: item).contains(where: \.isCompleted) else { continue }
                if let part = try fetchExercise(id: item.exerciseId)?.category { parts.insert(part) }
            }
        }
        return BodyPart.allCases.filter(parts.contains)
    }

    /// 指定日の、種目が1つ以上あるセッション（S25 のカードに並べる。予定・実施中も含め、カードに状態を出す）。
    func recordedSessions(on day: Date, calendar: Calendar = .current) throws -> [WorkoutSession] {
        try fetchSessions(on: day, calendar: calendar).filter { try !fetchExercises(sessionId: $0.id).isEmpty }
    }

    /// セッションを ID から引く。
    func session(id: UUID) -> WorkoutSession? {
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// 並べる基準の日時（開始していれば開始時刻、なければ日付）。
    static func sortDate(of session: WorkoutSession) -> Date {
        session.startedAt ?? session.date
    }

    /// 筋トレ（重さ／回数）の完了セットのボリューム。記録タイプが分からないときも重量×回数で数える。
    static func volume(of sets: [WorkoutSet], recordType: RecordType?) -> Double {
        guard recordType == nil || recordType == .weightReps else { return 0 }
        return Calculations.exerciseVolume(sets: sets.map { ($0.weightKg, $0.reps, $0.isCompleted) })
    }

    /// 有酸素（時間／kcal）の完了セットの kcal。
    static func kcal(of sets: [WorkoutSet], recordType: RecordType?) -> Double {
        guard recordType == .timeKcal else { return 0 }
        return sets.filter(\.isCompleted).reduce(0) { $0 + $1.kcal }
    }
}

extension Calculations {
    /// 前回比の表示（S13）。例: +52 kg / ±0 kg / -10 kg。小数は第1位まで。
    static func formatVolumeDiff(_ diff: Double) -> String {
        let rounded = (diff * 10).rounded() / 10
        if rounded == 0 { return "±0 kg" }
        let sign = rounded > 0 ? "+" : "-"
        return "\(sign)\(formatKg(abs(rounded))) kg"
    }

    /// 重量の表示。整数なら小数点なし、それ以外は小数第1位まで（例: 52、52.5）。
    static func formatKg(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.1f", rounded)
    }
}
