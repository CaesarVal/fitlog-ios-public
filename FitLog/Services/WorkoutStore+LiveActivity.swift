import Foundation
import SwiftData

/// トレーニング中のライブアクティビティに出す中身を、記録から作る。
extension WorkoutStore {

    /// 実施中のトレーニングの表示内容。実施中でなければ nil。
    /// 今の種目 = 完了していないセットがある最初の種目（並び順）。全部終わっていれば最後の種目。
    func liveSnapshot(for session: WorkoutSession) throws -> WorkoutLiveSnapshot? {
        guard session.status == .inProgress, let startedAt = session.startedAt else { return nil }
        let items = try fetchExercises(sessionId: session.id)
        guard !items.isEmpty else {
            return WorkoutLiveSnapshot(sessionId: session.id, startedAt: startedAt, exerciseName: nil,
                                       exerciseNumber: 0, exerciseCount: 0, completedSets: 0, totalSets: 0)
        }
        var current = items.count - 1
        var currentSets: [WorkoutSet] = []
        for (index, item) in items.enumerated() {
            let sets = try fetchSets(of: item)
            if sets.contains(where: { !$0.isCompleted }) {
                current = index
                currentSets = sets
                break
            }
            if index == items.count - 1 { currentSets = sets }
        }
        let name = try fetchExercise(id: items[current].exerciseId)?.name
        return WorkoutLiveSnapshot(sessionId: session.id, startedAt: startedAt, exerciseName: name,
                                   exerciseNumber: current + 1, exerciseCount: items.count,
                                   completedSets: currentSets.filter(\.isCompleted).count,
                                   totalSets: currentSets.count)
    }

    /// 記録にある実施中のトレーニングの表示内容（アプリが前面に戻ったとき用）。なければ nil。
    func activeLiveSnapshot() throws -> WorkoutLiveSnapshot? {
        guard let session = try activeSession() else { return nil }
        return try liveSnapshot(for: session)
    }
}
