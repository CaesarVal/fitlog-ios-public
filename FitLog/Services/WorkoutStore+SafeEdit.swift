import Foundation
import SwiftData

/// 種目の削除とセットの増減を、保存の結果まで含めて行う（S08/S09）。
/// 保存に失敗したら、その操作だけを元に戻して false を返す。ほかの未保存の入力
/// （重量・回数・メモなど）は context に残すので、そのまま再試行できる。
extension WorkoutStore {

    /// セットを追加して保存する。失敗したら追加したセットを取り除く。
    func addSetAndSave(to workoutExercise: WorkoutExercise) -> Bool {
        guard let set = try? addSet(to: workoutExercise) else { return false }
        guard save() else {
            context.delete(set)
            return false
        }
        return true
    }

    /// 末尾のセットを削除して保存する。失敗したら同じ値のセットを戻す。
    /// 最後の1セットは削除しない（そのときは何もせず true）。
    func removeLastSetAndSave(from workoutExercise: WorkoutExercise) -> Bool {
        guard let current = try? fetchSets(of: workoutExercise) else { return false }
        guard current.count > 1, let last = current.last else { return true }
        let snapshot = SetSnapshot(last)
        context.delete(last)
        guard save() else {
            context.insert(snapshot.make(workoutExerciseId: workoutExercise.id))
            return false
        }
        return true
    }

    /// 種目を削除して保存する。失敗したら種目・セット・並び順を元に戻す。
    /// 子の取得に失敗したら何も消さずに false。
    func deleteExerciseAndSave(_ workoutExercise: WorkoutExercise) -> Bool {
        // 取得は1回だけ。同じ結果を、復元用の写しと削除の両方に使う（食い違いでセットが欠けないように）。
        guard let sets = try? fetchSets(of: workoutExercise),
              let siblings = try? fetchExercises(sessionId: workoutExercise.sessionId) else { return false }
        let snapshot = ExerciseSnapshot(workoutExercise, sets: sets)
        let orders = Dictionary(uniqueKeysWithValues: siblings.map { ($0.id, $0.order) })
        let groups = Dictionary(uniqueKeysWithValues: siblings.map { ($0.id, $0.supersetGroupId) })
        do {
            try deleteExercise(workoutExercise, sets: sets, siblings: siblings)
        } catch {
            return false
        }
        guard save() else {
            for item in siblings where item.id != workoutExercise.id {
                if let order = orders[item.id] { item.order = order }
                if let group = groups[item.id] { item.supersetGroupId = group }
            }
            snapshot.restore(into: context)
            return false
        }
        return true
    }
}

extension WorkoutStore {

    /// 1つの操作だけを保存する。先にそれまでの入力を保存してから操作し、
    /// 操作の保存に失敗したら rollback で操作だけを取り消す（それまでの入力は保存済みなので戻らない）。
    /// 最初の保存に失敗したら、操作せずに false（入力は context に残る）。
    func performIsolated(_ change: () throws -> Void) -> Bool {
        guard save() else { return false }
        do {
            try change()
        } catch {
            context.rollback()
            return false
        }
        guard save() else {
            context.rollback()
            return false
        }
        return true
    }

    /// 記録全体を削除して保存する（S08 の右上メニュー）。
    func deleteSessionAndSave(_ session: WorkoutSession) -> Bool {
        performIsolated { try deleteSession(session) }
    }

    /// 記録全体を削除して保存し、保存できたらその記録の休憩だけを止める（S08 の右上メニュー）。
    /// 削除したモデルは読まない。止める休憩は、呼び出し側が先に持っている sessionId で決める。
    /// 保存に失敗したとき、または休憩がほかの記録のものなら止めない。
    @MainActor
    func deleteSessionAndStopRest(_ session: WorkoutSession, sessionId: UUID, rest: RestTimerController) -> Bool {
        guard deleteSessionAndSave(session) else { return false }
        rest.stop(ifSessionId: sessionId)
        return true
    }

    /// 選んだ種目を、開いているトレーニング（S08/S09）の末尾へ追加して保存する（2026-12-16 本人要望）。
    /// 実施中でもそのまま足す（状態や開始時刻は変えない）。記録が見つからない・保存に失敗したら false（追加は取り消す）。
    func addExercisesAndSave(_ list: [Exercise], toSessionId sessionId: UUID) -> Bool {
        guard !list.isEmpty else { return false }
        return performIsolated {
            guard let session = try fetchSession(id: sessionId) else { throw WorkoutStoreError.sessionNotFound }
            for exercise in list {
                try addExercise(exercise, to: session)
            }
        }
    }

    /// 選んだ種目をその日の予定のセッションへ追加して保存する（S05/S06/S07）。失敗したら nil。
    func addExercisesAndSave(_ list: [Exercise], on day: Date, calendar: Calendar = .current) -> WorkoutSession? {
        var session: WorkoutSession?
        let ok = performIsolated { session = try addExercises(list, on: day, calendar: calendar) }
        return ok ? session : nil
    }
}

/// 追加先の記録が見つからないなど。
enum WorkoutStoreError: Error {
    case sessionNotFound
}

/// 削除したセットを戻すための写し。戻すときは新しい ID で作る
/// （削除の保存に失敗した元の行と ID がぶつからないように。セットの ID はどこからも参照されない）。
struct SetSnapshot {
    let order: Int
    let weightKg: Double
    let reps: Int
    let durationSec: Int
    let kcal: Double
    let isCompleted: Bool
    let completedAt: Date?

    init(_ set: WorkoutSet) {
        order = set.order
        weightKg = set.weightKg
        reps = set.reps
        durationSec = set.durationSec
        kcal = set.kcal
        isCompleted = set.isCompleted
        completedAt = set.completedAt
    }

    /// 同じセットへ値を書き戻す（失敗したときの取り消し用）。
    func apply(to set: WorkoutSet) {
        set.weightKg = weightKg
        set.reps = reps
        set.durationSec = durationSec
        set.kcal = kcal
        set.isCompleted = isCompleted
        set.completedAt = completedAt
    }

    func make(workoutExerciseId: UUID) -> WorkoutSet {
        WorkoutSet(workoutExerciseId: workoutExerciseId, order: order, weightKg: weightKg, reps: reps,
                   durationSec: durationSec, kcal: kcal, isCompleted: isCompleted, completedAt: completedAt)
    }
}

/// 削除した種目（とそのセット）を戻すための写し。
struct ExerciseSnapshot {
    let sessionId: UUID
    let exerciseId: UUID
    let order: Int
    let restSec: Int
    let memo: String
    let supersetGroupId: UUID?
    let sets: [SetSnapshot]

    init(_ item: WorkoutExercise, sets: [WorkoutSet]) {
        sessionId = item.sessionId
        exerciseId = item.exerciseId
        order = item.order
        restSec = item.restSec
        memo = item.memo
        supersetGroupId = item.supersetGroupId
        self.sets = sets.map(SetSnapshot.init)
    }

    @discardableResult
    func restore(into context: ModelContext) -> WorkoutExercise {
        let item = WorkoutExercise(sessionId: sessionId, exerciseId: exerciseId, order: order,
                                   restSec: restSec, memo: memo, supersetGroupId: supersetGroupId)
        context.insert(item)
        for set in sets {
            context.insert(set.make(workoutExerciseId: item.id))
        }
        return item
    }
}
