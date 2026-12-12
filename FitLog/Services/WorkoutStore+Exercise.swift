import Foundation
import SwiftData

/// S10「記録」タブの1日分（完了したセッション1件ぶん）。
struct ExerciseDayRecord: Identifiable {
    var id: UUID { session.id }
    let session: WorkoutSession
    let sets: [WorkoutSet]
    let recordType: RecordType

    var date: Date { WorkoutStore.sortDate(of: session) }
    /// その日の総ボリューム（完了セット）。
    var volumeKg: Double { WorkoutStore.volume(of: sets, recordType: recordType) }
    /// その日の消費カロリー（完了セット）。
    var kcal: Double { WorkoutStore.kcal(of: sets, recordType: recordType) }
    /// その日の最大RM（推定1RMの最大）。
    var maxRM: Double { completed.map(\.estimated1RMKg).max() ?? 0 }
    /// その日の最大ボリューム（1セットの重量×回数の最大）。
    var maxSetVolume: Double { Calculations.maxSetVolume(sets: completed.map { ($0.weightKg, $0.reps) }) }

    private var completed: [WorkoutSet] { sets.filter(\.isCompleted) }
}

/// S10「記録」タブの中身（SPEC.md §3 S10、§6）。
struct ExerciseStats {
    /// 古い順。
    let days: [ExerciseDayRecord]

    /// 最大RM（全完了セットの推定1RMの最大）。
    var bestRM: Double { days.map(\.maxRM).max() ?? 0 }
    /// 最大重量（完了セットの重量の最大）。
    var bestWeight: Double { days.flatMap { $0.sets.filter(\.isCompleted).map(\.weightKg) }.max() ?? 0 }
    /// 最大ボリューム重量（1セットの重量×回数の最大）。
    var bestSetVolume: Double { days.map(\.maxSetVolume).max() ?? 0 }
}

extension WorkoutStore {

    // MARK: - S10 記録

    /// その種目の完了した記録（完了セットのあるもの）を古い順に。
    func exerciseStats(exerciseId: UUID) throws -> ExerciseStats {
        let recordType = try fetchExercise(id: exerciseId)?.recordType ?? .weightReps
        let items = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == exerciseId }))
        // 同じセッションに同じ種目が複数あれば1日分にまとめる
        var setsBySession: [UUID: [WorkoutSet]] = [:]
        var sessions: [UUID: WorkoutSession] = [:]
        for item in items {
            guard let session = try fetchSession(id: item.sessionId), session.status == .completed else { continue }
            let done = try fetchSets(of: item).filter(\.isCompleted)
            guard !done.isEmpty else { continue }
            setsBySession[session.id, default: []].append(contentsOf: done)
            sessions[session.id] = session
        }
        let days = sessions.values
            .map { ExerciseDayRecord(session: $0, sets: setsBySession[$0.id] ?? [], recordType: recordType) }
            .sorted { $0.date < $1.date }
        return ExerciseStats(days: days)
    }

    // MARK: - S10 設定・お気に入り

    /// お気に入りを切り替えて保存する。失敗したら元に戻して false。
    func toggleFavoriteAndSave(_ exercise: Exercise) -> Bool {
        let old = exercise.isFavorite
        return performReverting({ exercise.isFavorite = !old }, revert: { exercise.isFavorite = old })
    }

    /// メニューリストから非表示にして保存する（過去の記録はそのまま残す。SPEC.md §5）。
    func hideAndSave(_ exercise: Exercise) -> Bool {
        let old = exercise.isHidden
        return performReverting({ hide(exercise) }, revert: { exercise.isHidden = old })
    }

    /// 記録を別の種目へ付け替えて保存する（S10「データを移行する」）。付け替えた件数を返し、失敗したら nil。
    func migrateRecordsAndSave(from source: Exercise, to target: Exercise) -> Int? {
        guard source.id != target.id else { return nil }
        let sourceId = source.id, targetId = target.id
        var moved: [WorkoutExercise] = []
        let ok = performReverting({
            moved = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == sourceId }))
            for item in moved { item.exerciseId = targetId }
        }, revert: {
            for item in moved { item.exerciseId = sourceId }
        })
        return ok ? moved.count : nil
    }

    // MARK: - S11 種目メニュー

    /// 休憩時間を変えて保存する。
    func setRestAndSave(_ item: WorkoutExercise, seconds: Int) -> Bool {
        let old = item.restSec
        return performReverting({ item.restSec = max(0, seconds) }, revert: { item.restSec = old })
    }

    /// 種目を交換して保存する（セットはそのまま残し、休憩時間は新しい種目の初期値にする）。
    func replaceExerciseAndSave(_ item: WorkoutExercise, with exercise: Exercise) -> Bool {
        guard item.exerciseId != exercise.id else { return true }
        let oldExercise = item.exerciseId, oldRest = item.restSec
        return performReverting({
            item.exerciseId = exercise.id
            item.restSec = exercise.defaultRestSec
        }, revert: {
            item.exerciseId = oldExercise
            item.restSec = oldRest
        })
    }

    /// 同じセッションの別の種目とスーパーセットにして保存する。相手がすでにスーパーセットなら、その組に加わる。
    func addSupersetAndSave(_ item: WorkoutExercise, with partner: WorkoutExercise) -> Bool {
        guard item.id != partner.id, item.sessionId == partner.sessionId else { return false }
        let before = try? groupSnapshot(sessionId: item.sessionId)
        return performReverting({
            let group = partner.supersetGroupId ?? item.supersetGroupId ?? UUID()
            let old = item.supersetGroupId
            item.supersetGroupId = group
            partner.supersetGroupId = group
            if let old, old != group { try dissolveIfAlone(group: old, sessionId: item.sessionId) }
        }, revert: { restore(before) })
    }

    /// スーパーセットから外して保存する。組に1件しか残らなければ、その組も解く。
    func removeSupersetAndSave(_ item: WorkoutExercise) -> Bool {
        guard let group = item.supersetGroupId else { return true }
        let before = try? groupSnapshot(sessionId: item.sessionId)
        return performReverting({
            item.supersetGroupId = nil
            try dissolveIfAlone(group: group, sessionId: item.sessionId)
        }, revert: { restore(before) })
    }

    /// 同じトレーニングの種目ごとのスーパーセットの組（失敗したときに戻すため）。
    private func groupSnapshot(sessionId: UUID) throws -> [(WorkoutExercise, UUID?)] {
        try fetchExercises(sessionId: sessionId).map { ($0, $0.supersetGroupId) }
    }

    private func restore(_ snapshot: [(WorkoutExercise, UUID?)]?) {
        snapshot?.forEach { $0.0.supersetGroupId = $0.1 }
    }

    /// performIsolated に加え、失敗したら値を自分で元に戻す
    /// （保存済みのオブジェクトの値の変更は、rollback だけでは戻らないことがあるため）。
    private func performReverting(_ change: () throws -> Void, revert: () -> Void) -> Bool {
        if performIsolated(change) { return true }
        revert()
        return false
    }

    private func dissolveIfAlone(group: UUID, sessionId: UUID) throws {
        let members = try fetchExercises(sessionId: sessionId).filter { $0.supersetGroupId == group }
        if members.count == 1 { members[0].supersetGroupId = nil }
    }

    /// 休憩タイマーの通知を出してよいか（S23。設定がなければオン）。
    func restTimerNotificationEnabled() -> Bool {
        (try? context.fetch(FetchDescriptor<NotificationSetting>()).first?.restTimerEnabled) ?? true
    }
}

/// S11 の休憩時間の選択肢（30秒刻み、0〜5分）。
enum RestOptions {
    static let seconds: [Int] = stride(from: 0, through: 300, by: 30).map { $0 }
}
