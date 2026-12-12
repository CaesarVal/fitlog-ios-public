import Foundation
import SwiftData
import os

/// セッション・種目・セットの保存と削除をまとめる窓口（SPEC.md §5「データ一貫性ルール」）。
/// モデル同士は UUID で参照するため、取得・削除の連鎖・中断復帰はここに一集約する。
/// 画面からは直接 insert / delete せず、この型を通す。
struct WorkoutStore {
    let context: ModelContext
    /// 保存の差し替え（テストで保存の失敗を再現するため）。nil なら context.save()。
    var saveHandler: (() throws -> Void)? = nil

    // MARK: - 取得

    /// セッション内の種目（並び順）。
    func exercises(in session: WorkoutSession) -> [WorkoutExercise] {
        let sessionId = session.id
        let descriptor = FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.sessionId == sessionId },
            sortBy: [SortDescriptor(\.order)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// 種目のセット（並び順）。
    func sets(of workoutExercise: WorkoutExercise) -> [WorkoutSet] {
        let workoutExerciseId = workoutExercise.id
        let descriptor = FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { $0.workoutExerciseId == workoutExerciseId },
            sortBy: [SortDescriptor(\.order)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// 種目マスタを ID から引く。
    func exercise(id: UUID) -> Exercise? {
        var descriptor = FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// 実施中（inProgress）のセッション。アプリ再起動後の復帰に使う。
    /// 複数ある場合は開始が新しいものを返す。
    /// 列挙型は SwiftData の述語で比較できないため、取得後に絞り込む。
    /// 取得に失敗したら投げる（失敗を「実施中なし」と取り違えて新しい記録へ進まないように）。
    func activeSession() throws -> WorkoutSession? {
        try context.fetch(FetchDescriptor<WorkoutSession>())
            .filter { $0.status == .inProgress }
            .max { ($0.startedAt ?? $0.date) < ($1.startedAt ?? $1.date) }
    }

    /// 指定日のセッション（作成順）。
    func sessions(on day: Date, calendar: Calendar = .current) -> [WorkoutSession] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// 種目ごとの実施回数（終了したセッションで行った回数）。S06 の種目行に出す。
    func usageCounts() -> [UUID: Int] {
        let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let completed = Set(sessions.filter { $0.status == .completed }.map(\.id))
        let items = (try? context.fetch(FetchDescriptor<WorkoutExercise>())) ?? []
        var counts: [UUID: Int] = [:]
        var seen = Set<String>()
        for item in items where completed.contains(item.sessionId) {
            // 同じセッションに同じ種目が2回あっても1回と数える。
            guard seen.insert("\(item.sessionId)-\(item.exerciseId)").inserted else { continue }
            counts[item.exerciseId, default: 0] += 1
        }
        return counts
    }

    /// 指定日の予定（planned）のセッション。なければ nil。取得に失敗したら投げる
    /// （失敗を「予定なし」と取り違えて、同じ日に予定を二重に作らないように）。
    func plannedSession(on day: Date, calendar: Calendar = .current) throws -> WorkoutSession? {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        let descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date)]
        )
        return try context.fetch(descriptor).last { $0.status == .planned }
    }

    // MARK: - 更新用の取得（失敗を0件と取り違えないよう、エラーを呼び出し元へ返す）

    /// セッションを ID から引く（取得の失敗を投げる）。
    func fetchSession(id: UUID) throws -> WorkoutSession? {
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// 指定日のセッション（作成順。取得の失敗を投げる）。
    func fetchSessions(on day: Date, calendar: Calendar = .current) throws -> [WorkoutSession] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return try context.fetch(FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date)]
        ))
    }

    /// 種目マスタを ID から引く（取得の失敗を投げる）。
    func fetchExercise(id: UUID) throws -> Exercise? {
        var descriptor = FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// セッションの種目（並び順）。
    func fetchExercises(sessionId: UUID) throws -> [WorkoutExercise] {
        try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.sessionId == sessionId },
            sortBy: [SortDescriptor(\.order)]
        ))
    }

    /// 種目のセット（並び順）。
    func fetchSets(of workoutExercise: WorkoutExercise) throws -> [WorkoutSet] {
        let workoutExerciseId = workoutExercise.id
        return try context.fetch(FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { $0.workoutExerciseId == workoutExerciseId },
            sortBy: [SortDescriptor(\.order)]
        ))
    }

    // MARK: - 作成・変更

    /// 予定（planned）のセッションを作る。種目を追加する時点で呼ぶ（空のセッションを残さない）。
    @discardableResult
    func makeSession(on date: Date = Date()) -> WorkoutSession {
        let session = WorkoutSession(date: date, status: .planned)
        context.insert(session)
        return session
    }

    /// セッションの末尾に種目を追加する。休憩時間は種目マスタのデフォルト、空のセットを1つ付ける。
    @discardableResult
    func addExercise(_ exercise: Exercise, to session: WorkoutSession) throws -> WorkoutExercise {
        let order = (try fetchExercises(sessionId: session.id).map(\.order).max() ?? -1) + 1
        let item = WorkoutExercise(
            sessionId: session.id,
            exerciseId: exercise.id,
            order: order,
            restSec: exercise.defaultRestSec
        )
        context.insert(item)
        context.insert(WorkoutSet(workoutExerciseId: item.id, order: 0))
        return item
    }

    /// 選んだ種目を、その日の予定のセッションへ順に追加する（S05/S06/S07 の「追加」）。
    /// 予定のセッションがなければ、ここで作る（空のセッションを残さないため、作るのは追加の時点）。
    @discardableResult
    func addExercises(_ list: [Exercise], on day: Date, calendar: Calendar = .current) throws -> WorkoutSession {
        let session = try plannedSession(on: day, calendar: calendar) ?? makeSession(on: day)
        for exercise in list {
            try addExercise(exercise, to: session)
        }
        return session
    }

    /// セットを末尾に追加する。直前のセットの重量・回数・秒数・kcal を引き継ぎ、完了は外す。
    @discardableResult
    func addSet(to workoutExercise: WorkoutExercise) throws -> WorkoutSet {
        let current = try fetchSets(of: workoutExercise)
        let last = current.last
        let set = WorkoutSet(
            workoutExerciseId: workoutExercise.id,
            order: (last?.order ?? -1) + 1,
            weightKg: last?.weightKg ?? 0,
            reps: last?.reps ?? 0,
            durationSec: last?.durationSec ?? 0,
            kcal: last?.kcal ?? 0
        )
        context.insert(set)
        return set
    }

    /// 末尾のセットを削除する（「− セット削除」）。最後の1セットは残す。
    func removeLastSet(from workoutExercise: WorkoutExercise) throws {
        let current = try fetchSets(of: workoutExercise)
        guard current.count > 1, let last = current.last else { return }
        context.delete(last)
    }

    /// トレーニングを開始する（S08 → S09）。
    func start(_ session: WorkoutSession, at date: Date = Date()) {
        session.status = .inProgress
        if session.startedAt == nil { session.startedAt = date }
    }

    /// トレーニングを終了する（S09 → S13）。
    func finish(_ session: WorkoutSession, at date: Date = Date()) {
        session.status = .completed
        session.endedAt = date
    }

    // MARK: - 削除（連鎖の規則は SPEC.md §5）
    // 子を先にすべて取得してから消す。取得に失敗したら何も消さずに投げる（親だけが消えて子が残らないように）。

    /// セッションを削除する。配下の種目とセットも一緒に削除する。
    func deleteSession(_ session: WorkoutSession) throws {
        let sessionId = session.id
        let items = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.sessionId == sessionId }))
        let children = try items.map { ($0, try fetchSets(of: $0)) }
        for (item, sets) in children {
            sets.forEach(context.delete)
            context.delete(item)
        }
        context.delete(session)
    }

    /// セッション内の種目を削除する。配下のセットも一緒に削除し、残りの並び順を詰める。
    func deleteExercise(_ workoutExercise: WorkoutExercise) throws {
        try deleteExercise(workoutExercise,
                           sets: try fetchSets(of: workoutExercise),
                           siblings: try fetchExercises(sessionId: workoutExercise.sessionId))
    }

    /// 取得済みの子（セット）と兄弟（同じセッションの種目）を使って削除する。取得はしない。
    func deleteExercise(_ workoutExercise: WorkoutExercise, sets: [WorkoutSet], siblings: [WorkoutExercise]) throws {
        let itemId = workoutExercise.id
        let group = workoutExercise.supersetGroupId
        let remaining = siblings.sorted { $0.order < $1.order }.filter { $0.id != itemId }
        sets.forEach(context.delete)
        context.delete(workoutExercise)
        for (index, item) in remaining.enumerated() {
            item.order = index
        }
        // スーパーセットの組が1件だけになったら、その組も解く（S11）
        if let group {
            let members = remaining.filter { $0.supersetGroupId == group }
            if members.count == 1 { members[0].supersetGroupId = nil }
        }
    }

    /// ルーティンを削除する。配下の RoutineExercise だけを削除し、過去の履歴には触れない。
    func deleteRoutine(_ routine: Routine) throws {
        let routineId = routine.id
        let items = try context.fetch(FetchDescriptor<RoutineExercise>(predicate: #Predicate { $0.routineId == routineId }))
        items.forEach(context.delete)
        context.delete(routine)
    }


    /// 種目マスタは削除せず、メニューから非表示にする。過去の履歴は参照を保ったまま残る。
    func hide(_ exercise: Exercise) {
        exercise.isHidden = true
    }

    /// 変更を保存する。失敗したら false を返し、未保存の変更は context に残す（入力を失わない）。
    /// 画面遷移を伴う操作（開始・終了・追加）は、結果を見て失敗時にその場へ留まること。
    @discardableResult
    func save() -> Bool {
        do {
            if let saveHandler { try saveHandler() } else { try context.save() }
            return true
        } catch {
            Self.logger.error("保存に失敗しました: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// トレーニングを開始して保存する。保存に失敗したら開始前の状態に戻し、false を返す。
    /// 実施中の記録がほかにあれば開始せず、その記録を返す（二重開始を防ぐ）。
    /// 実施中の記録を確認できないときも開始しない。
    func startAndSave(_ session: WorkoutSession, at date: Date = Date()) -> StartResult {
        let active: WorkoutSession?
        do {
            active = try activeSession()
        } catch {
            return .failed
        }
        if let active, active.id != session.id {
            return .otherActive(active.id)
        }
        let previous = (session.status, session.startedAt)
        start(session, at: date)
        guard save() else {
            (session.status, session.startedAt) = previous
            return .failed
        }
        return .started
    }

    /// トレーニングを終了して保存する。保存に失敗したら実施中に戻し、false を返す。
    /// セットの入力などほかの未保存の変更は残すので、そのまま再試行できる。
    func finishAndSave(_ session: WorkoutSession, at date: Date = Date()) -> Bool {
        let previous = (session.status, session.endedAt)
        finish(session, at: date)
        guard save() else {
            (session.status, session.endedAt) = previous
            return false
        }
        return true
    }

    private static let logger = Logger(subsystem: "com.fitlog.FitLog", category: "WorkoutStore")
}

/// トレーニング開始の結果。
enum StartResult: Equatable {
    /// 開始して保存した。
    case started
    /// 保存できなかった、または実施中の記録を確認できなかった（開始していない）。
    case failed
    /// ほかの記録が実施中（開始していない）。その記録の ID。
    case otherActive(UUID)
}
