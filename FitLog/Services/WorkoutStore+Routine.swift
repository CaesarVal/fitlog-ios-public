import Foundation
import SwiftData

/// ルーティン1件の一覧表示用（S16・S07）。
struct RoutineSummary: Identifiable {
    var id: UUID { routine.id }
    let routine: Routine
    let exerciseCount: Int
    /// 種目の部位（BodyPart の定義順、重複なし）。
    let bodyParts: [BodyPart]
}

/// ルーティンの種目1件（S20）。
struct RoutineEntry: Identifiable {
    var id: UUID { item.id }
    let item: RoutineExercise
    /// 種目マスタ。消えていれば nil。
    let exercise: Exercise?
}

/// MYルーティン（SPEC.md §3 S07・S16・S19・S20）。公式テンプレートは作らない。
/// 保存の方針はほかの画面と同じ：それまでの入力を先に保存し、失敗したらこの操作だけを取り消す。
extension WorkoutStore {

    // MARK: - 読み込み

    /// MYルーティンリスト（並び順）。
    func routineSummaries() throws -> [RoutineSummary] {
        let routines = try context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))
        let items = try context.fetch(FetchDescriptor<RoutineExercise>())
        let exercises = Dictionary(try context.fetch(FetchDescriptor<Exercise>()).map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        let byRoutine = Dictionary(grouping: items, by: \.routineId)
        return routines.map { routine in
            let own = byRoutine[routine.id] ?? []
            let parts = Set(own.compactMap { exercises[$0.exerciseId]?.category })
            return RoutineSummary(routine: routine, exerciseCount: own.count,
                                  bodyParts: BodyPart.allCases.filter(parts.contains))
        }
    }

    func fetchRoutine(id: UUID) throws -> Routine? {
        try context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })).first
    }

    /// ルーティンの種目（並び順）。
    func routineEntries(routineId: UUID) throws -> [RoutineEntry] {
        try routineItems(routineId: routineId).map { RoutineEntry(item: $0, exercise: try fetchExercise(id: $0.exerciseId)) }
    }

    func routineItems(routineId: UUID) throws -> [RoutineExercise] {
        try context.fetch(FetchDescriptor<RoutineExercise>(predicate: #Predicate { $0.routineId == routineId },
                                                           sortBy: [SortDescriptor(\.order)]))
    }

    // MARK: - 作成・名前・コピー・削除（S16・S19）

    /// 名前の前後の空白を除いたもの。空なら作成・変更しない（S19：名前未入力時はボタン無効）。
    static func routineName(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// ルーティンを作成して保存する（リストの末尾）。名前が空・保存に失敗したら nil。
    func createRoutineAndSave(name text: String) -> Routine? {
        guard let name = Self.routineName(text) else { return nil }
        var created: Routine?
        let ok = performIsolated {
            let last = try context.fetch(FetchDescriptor<Routine>()).map(\.order).max() ?? -1
            let routine = Routine(name: name, order: last + 1)
            context.insert(routine)
            created = routine
        }
        return ok ? created : nil
    }

    /// 名前を変えて保存する。空の名前にはしない（false）。
    func renameRoutineAndSave(_ routine: Routine, to text: String) -> Bool {
        guard let name = Self.routineName(text) else { return false }
        guard name != routine.name else { return true }
        let old = routine.name
        return performReverting({ routine.name = name }, revert: { routine.name = old })
    }

    /// S19 で種目を選びに進む前に、ルーティンを用意する（初回は作成、選択画面から戻ったあとは名前を合わせる）。
    /// 作成済みのルーティンを読み込めなかったときは、新しく作らずに失敗にする（二重作成を防ぐ）。
    /// 作成済みのルーティンが見つからない（ほかで削除された）ときだけ作り直す。
    func prepareRoutineForPick(existingId: UUID?, name: String,
                               fetch: ((UUID) throws -> Routine?)? = nil) -> Result<Routine, RoutinePrepareError> {
        guard Self.routineName(name) != nil else { return .failure(.invalidName) }
        if let existingId {
            let found: Routine?
            do {
                found = try (fetch ?? { try fetchRoutine(id: $0) })(existingId)
            } catch {
                return .failure(.loadFailed)
            }
            if let found {
                return renameRoutineAndSave(found, to: name) ? .success(found) : .failure(.saveFailed)
            }
        }
        return createRoutineAndSave(name: name).map { .success($0) } ?? .failure(.saveFailed)
    }

    /// S20 の入力（名前と目標セット）を保存する。名前が空なら名前は変えない。
    /// 失敗したら false（画面の入力と、ルーティンへ反映した目標セットはそのまま残すので、再試行できる）。
    func saveRoutineEdits(_ routine: Routine, name: String) -> Bool {
        if let newName = Self.routineName(name), newName != routine.name {
            guard renameRoutineAndSave(routine, to: newName) else { return false }
        }
        return save()
    }

    /// コピー名（例: 宅トレ 全身 → 宅トレ 全身のコピー）。
    static func copyName(of name: String) -> String { "\(name)のコピー" }

    /// ルーティンを種目・目標セットごとコピーして保存する（リストの末尾）。失敗したら nil。
    func copyRoutineAndSave(_ source: Routine) -> Routine? {
        var created: Routine?
        let ok = performIsolated {
            let last = try context.fetch(FetchDescriptor<Routine>()).map(\.order).max() ?? -1
            let routine = Routine(name: Self.copyName(of: source.name), order: last + 1)
            context.insert(routine)
            for item in try routineItems(routineId: source.id) {
                context.insert(RoutineExercise(routineId: routine.id, exerciseId: item.exerciseId,
                                               order: item.order, sets: item.sets))
            }
            created = routine
        }
        return ok ? created : nil
    }

    /// ルーティンを削除して保存する（過去のトレーニング記録には触れない）。失敗したらこの操作だけ取り消す。
    func deleteRoutineAndSave(_ routine: Routine) -> Bool {
        performIsolated { try deleteRoutine(routine) }
    }

    // MARK: - 種目の追加・削除（S19・S20）

    /// メニューから選んだ種目を末尾に足して保存する。目標セットは空のセット1つ（S20 で入力する）。
    func addExercisesToRoutineAndSave(_ list: [Exercise], routineId: UUID) -> Bool {
        guard !list.isEmpty else { return false }
        return performIsolated {
            var order = (try routineItems(routineId: routineId).map(\.order).max() ?? -1) + 1
            for exercise in list {
                context.insert(RoutineExercise(routineId: routineId, exerciseId: exercise.id, order: order,
                                               sets: [Self.blankTarget(for: exercise.recordType)]))
                order += 1
            }
        }
    }

    /// 履歴から選んだ種目を、そのときのセット（重さ・回数など）を目標にして末尾に足して保存する。
    /// 種目マスタが消えた種目は足さない。
    func addHistoryToRoutineAndSave(_ picked: [HistoryItem], routineId: UUID) -> Bool {
        let usable = picked.filter { $0.exercise != nil }
        guard !usable.isEmpty else { return false }
        return performIsolated {
            var order = (try routineItems(routineId: routineId).map(\.order).max() ?? -1) + 1
            for source in usable {
                let type = source.exercise?.recordType ?? .weightReps
                let targets = source.sets.sorted { $0.order < $1.order }.map { Self.target(from: $0, recordType: type) }
                context.insert(RoutineExercise(routineId: routineId, exerciseId: source.item.exerciseId, order: order,
                                               sets: targets.isEmpty ? [Self.blankTarget(for: type)] : targets))
                order += 1
            }
        }
    }

    /// ルーティンから種目を削除して保存する（並び順を詰める）。失敗したら種目と並び順を戻す。
    func deleteRoutineExerciseAndSave(_ item: RoutineExercise) -> Bool {
        guard let siblings = try? routineItems(routineId: item.routineId) else { return false }
        let itemId = item.id
        let orders = Dictionary(uniqueKeysWithValues: siblings.map { ($0.id, $0.order) })
        let remaining = siblings.filter { $0.id != itemId }
        return performReverting({
            context.delete(item)
            for (index, other) in remaining.enumerated() { other.order = index }
        }, revert: {
            for other in remaining { other.order = orders[other.id] ?? other.order }
        })
    }

    // MARK: - 目標セット（S20）

    /// 目標セットを書き換える（保存はしない。画面を離れるとき・ほかの操作の前に保存する）。
    func setTargets(_ sets: [RoutineTargetSet], of item: RoutineExercise) {
        item.setsJSON = RoutineExercise.encodeSets(sets)
    }

    /// 目標セットを1つ足して保存する（直前のセットの値を引き継ぐ）。
    func addTargetSetAndSave(to item: RoutineExercise, recordType: RecordType) -> Bool {
        let old = item.setsJSON
        var sets = item.sets
        sets.append(sets.last ?? Self.blankTarget(for: recordType))
        return performReverting({ setTargets(sets, of: item) }, revert: { item.setsJSON = old })
    }

    /// 末尾の目標セットを削除して保存する。最後の1つは残す（そのときは何もせず true）。
    func removeLastTargetSetAndSave(from item: RoutineExercise) -> Bool {
        var sets = item.sets
        guard sets.count > 1 else { return true }
        let old = item.setsJSON
        sets.removeLast()
        return performReverting({ setTargets(sets, of: item) }, revert: { item.setsJSON = old })
    }

    /// 記録タイプに合った空の目標セット（使う項目は0、使わない項目は nil）。
    static func blankTarget(for recordType: RecordType) -> RoutineTargetSet {
        switch recordType {
        case .weightReps: return RoutineTargetSet(weightKg: 0, reps: 0)
        case .timeKcal: return RoutineTargetSet(durationSec: 0, kcal: 0)
        case .timeOnly: return RoutineTargetSet(durationSec: 0)
        case .repsOnly: return RoutineTargetSet(reps: 0)
        }
    }

    /// 記録のセットから、記録タイプで使う項目だけを目標にする。
    static func target(from set: WorkoutSet, recordType: RecordType) -> RoutineTargetSet {
        switch recordType {
        case .weightReps: return RoutineTargetSet(weightKg: set.weightKg, reps: set.reps)
        case .timeKcal: return RoutineTargetSet(durationSec: set.durationSec, kcal: set.kcal)
        case .timeOnly: return RoutineTargetSet(durationSec: set.durationSec)
        case .repsOnly: return RoutineTargetSet(reps: set.reps)
        }
    }

    // MARK: - S07 ルーティンから選択

    /// ルーティンを今日の予定へ読み込んで保存する。その日の予定があれば末尾に足す。
    /// 目標セットを未完了のセットにし、休憩時間は種目の初期値。種目マスタが消えた種目は読み込まない。
    /// 読み込める種目がない・保存に失敗したら nil。
    func loadRoutineAndSave(_ routine: Routine, on day: Date, calendar: Calendar = .current) -> WorkoutSession? {
        guard let entries = try? routineEntries(routineId: routine.id) else { return nil }
        let usable = entries.compactMap { entry in entry.exercise.map { (entry.item, $0) } }
        guard !usable.isEmpty else { return nil }
        var target: WorkoutSession?
        let ok = performIsolated {
            let session = try plannedSession(on: day, calendar: calendar) ?? makeSession(on: day)
            var order = (try fetchExercises(sessionId: session.id).map(\.order).max() ?? -1) + 1
            for (source, exercise) in usable {
                let item = WorkoutExercise(sessionId: session.id, exerciseId: exercise.id,
                                           order: order, restSec: exercise.defaultRestSec)
                context.insert(item)
                let targets = source.sets
                if targets.isEmpty {
                    context.insert(WorkoutSet(workoutExerciseId: item.id, order: 0))
                }
                for (index, t) in targets.enumerated() {
                    context.insert(WorkoutSet(workoutExerciseId: item.id, order: index, weightKg: t.weightKg ?? 0,
                                              reps: t.reps ?? 0, durationSec: t.durationSec ?? 0, kcal: t.kcal ?? 0))
                }
                order += 1
            }
            target = session
        }
        return ok ? target : nil
    }
}

/// S19 でルーティンを用意できなかった理由。
enum RoutinePrepareError: Error, Equatable {
    case invalidName
    /// 作成済みのルーティンを読み込めなかった（新しくは作らない）。
    case loadFailed
    case saveFailed
}

/// S20 の目標セットの入力の検証。読めない・範囲外・非有限・整数でない値は nil（今の値を残す）。
/// 大きな数を貼り付けても、型の変換で落ちないように文字列から直接読む。
enum RoutineTargetInput {
    static let maxWeightKg: Double = 9_999
    static let maxReps = 9_999
    static let maxKcal: Double = 99_999

    /// 重さ（kg）。小数は2桁まで。
    static func weight(_ text: String) -> Double? { decimal(text, max: maxWeightKg) }

    /// 消費カロリー（kcal）。
    static func kcal(_ text: String) -> Double? { decimal(text, max: maxKcal) }

    /// 回数。整数だけ（「12.5」や「1e3」は読まない）。
    static func reps(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.allSatisfy(\.isASCII), trimmed.allSatisfy(\.isNumber),
              trimmed.count <= String(maxReps).count, let value = Int(trimmed), value <= maxReps else { return nil }
        return value
    }

    /// 表示用の文字列（整数ならそのまま、小数は2桁まで）。
    static func text(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%g", rounded)
    }

    private static func decimal(_ text: String, max: Double) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        // 数字と小数点だけ（「inf」「nan」「1e400」などは読まない）
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              trimmed.filter({ $0 == "." }).count <= 1, trimmed.count <= 12,
              let value = Double(trimmed), value.isFinite, value >= 0, value <= max else { return nil }
        let fraction = trimmed.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first ?? ""
        guard fraction.count <= 2 else { return nil }
        return value
    }
}
