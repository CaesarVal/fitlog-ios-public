import Foundation
import SwiftData

/// S10「記録」タブの1日分（同じ日に完了したセッションが複数あれば1日にまとめる）。
struct ExerciseDayRecord: Identifiable {
    var id: Date { day }
    /// その日の0時（端末の暦）。
    let day: Date
    /// その日のセット（完了セット。セッションの時刻順、各セッション内は並び順）。
    let sets: [WorkoutSet]
    let recordType: RecordType

    var date: Date { day }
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

/// 「データを移行する」の前に見せる対象範囲（S10）。
struct MigrationPreview: Equatable {
    /// 移す記録（移行元の種目が入った記録）の件数。予定・実施中を含む。
    let movingItems: Int
    /// そのうち予定・実施中の件数。
    let movingUnfinished: Int
    /// 移行先にもとからある記録の件数（そのまま残り、移した記録と見分けがつかなくなる）。
    let targetExisting: Int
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

    /// その種目の完了した記録（完了セットのあるもの）を、日ごとにまとめて古い順に。
    /// 同じ日に完了したセッションが複数あれば1日分に合算する（日付ナビ・グラフは日単位）。
    func exerciseStats(exerciseId: UUID, calendar: Calendar = .current) throws -> ExerciseStats {
        let recordType = try fetchExercise(id: exerciseId)?.recordType ?? .weightReps
        let items = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == exerciseId }))
        var entries: [(date: Date, order: Int, sets: [WorkoutSet])] = []
        for item in items {
            guard let session = try fetchSession(id: item.sessionId), session.status == .completed else { continue }
            let done = try fetchSets(of: item).filter(\.isCompleted).sorted { $0.order < $1.order }
            guard !done.isEmpty else { continue }
            entries.append((Self.sortDate(of: session), item.order, done))
        }
        entries.sort { $0.date != $1.date ? $0.date < $1.date : $0.order < $1.order }
        var days: [ExerciseDayRecord] = []
        for entry in entries {
            let day = calendar.startOfDay(for: entry.date)
            if let last = days.last, last.day == day {
                days[days.count - 1] = ExerciseDayRecord(day: day, sets: last.sets + entry.sets, recordType: recordType)
            } else {
                days.append(ExerciseDayRecord(day: day, sets: entry.sets, recordType: recordType))
            }
        }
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

    /// 「データを移行する」の対象範囲。移行先にもとからある記録も数える（事前に見せるため）。
    func migrationPreview(from source: Exercise, to target: Exercise) throws -> MigrationPreview {
        let sourceId = source.id, targetId = target.id
        let moving = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == sourceId }))
        let existing = try context.fetchCount(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == targetId }))
        var unfinished = 0
        for item in moving where try fetchSession(id: item.sessionId)?.status != .completed { unfinished += 1 }
        return MigrationPreview(movingItems: moving.count, movingUnfinished: unfinished, targetExisting: existing)
    }

    /// 記録を別の種目へ付け替えて保存する（S10「データを移行する」）。付け替えた件数を返し、失敗したら nil。
    /// 移した記録は移行先の記録と区別できなくなるため、逆向きに移しても元には戻らない（移行先の記録まで移る）。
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

    /// 種目を交換したときに今のセットがどうなるか（S11。確認の文面と処理を決める）。
    enum ReplaceEffect: Equatable {
        /// 入力前の空のセットだけ。確認せずに交換する。
        case untouched
        /// 同じ記録タイプ。入力済みのセットはそのまま新しい種目の記録になる（確認する）。
        case keepsSets(count: Int)
        /// 記録タイプが違う。入力済みの値と完了は消し、セット数だけ残す（確認する）。
        case clearsSets(count: Int)
    }

    /// 種目交換の影響を調べられなかった（今の種目のマスタがない）。
    enum ReplaceError: Error, Equatable {
        case missingMaster
    }

    /// 交換したときの影響。今の種目のマスタが見つからなければ throw する（記録タイプを推測しない）。
    func replaceEffect(_ item: WorkoutExercise, with exercise: Exercise) throws -> ReplaceEffect {
        let sets = try fetchSets(of: item)
        if Self.isUntouched(sets) { return .untouched }
        guard let current = try fetchExercise(id: item.exerciseId) else { throw ReplaceError.missingMaster }
        return current.recordType == exercise.recordType ? .keepsSets(count: sets.count) : .clearsSets(count: sets.count)
    }

    /// 種目交換の結果。
    enum ReplaceResult: Equatable {
        case replaced
        /// 確認したあとで状態が変わった・読み込めなかった・マスタがないため、何も変えずに中止した。
        case aborted
        /// 保存に失敗したので元に戻した。
        case saveFailed
    }

    /// 種目を交換して保存する。休憩時間は新しい種目の初期値にする。
    /// 記録タイプが違えば、セットの値と完了を消す（重さ／回数を時間／kcal に転用しない）。
    /// 交換の直前に影響を調べ直し、確認した影響（expected）と違う・調べられないときは何も変えずに中止する。
    func replaceExerciseAndSave(_ item: WorkoutExercise, with exercise: Exercise, expected: ReplaceEffect) -> ReplaceResult {
        guard item.exerciseId != exercise.id else { return .replaced }
        guard let sets = try? fetchSets(of: item),
              let effect = try? replaceEffect(item, with: exercise),
              effect == expected else { return .aborted }
        let clears: Bool
        switch effect {
        case .clearsSets: clears = true
        case .untouched, .keepsSets: clears = false
        }
        let oldExercise = item.exerciseId, oldRest = item.restSec
        let snapshots = sets.map { ($0, SetSnapshot($0)) }
        let ok = performReverting({
            item.exerciseId = exercise.id
            item.restSec = exercise.defaultRestSec
            if clears {
                for set in sets {
                    set.weightKg = 0; set.reps = 0; set.durationSec = 0; set.kcal = 0
                    set.setCompleted(false)
                }
            }
        }, revert: {
            item.exerciseId = oldExercise
            item.restSec = oldRest
            for (set, snapshot) in snapshots { snapshot.apply(to: set) }
        })
        return ok ? .replaced : .saveFailed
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
    func performReverting(_ change: () throws -> Void, revert: () -> Void) -> Bool {
        if performIsolated(change) { return true }
        revert()
        return false
    }

    private func dissolveIfAlone(group: UUID, sessionId: UUID) throws {
        let members = try fetchExercises(sessionId: sessionId).filter { $0.supersetGroupId == group }
        if members.count == 1 { members[0].supersetGroupId = nil }
    }

    /// 休憩タイマーの通知を出してよいか（S23）。正常に読めて設定がない初期状態だけオン。
    /// 読み込みに失敗したら false（オフにしていても予約してしまうのを防ぐ）。
    func restTimerNotificationEnabled() -> Bool {
        RestNotificationRule.enabled(Result { try context.fetch(FetchDescriptor<NotificationSetting>()).first?.restTimerEnabled })
    }
}

/// S11 の休憩時間の選択肢（30秒刻み、0〜5分）。
enum RestOptions {
    static let seconds: [Int] = stride(from: 0, through: 300, by: 30).map { $0 }
}
