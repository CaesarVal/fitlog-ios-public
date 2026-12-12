import Foundation
import SwiftData

/// 動作パターン（SPEC.md §7.1、CATALOG.md の一覧）。自作種目の作成時に選び、アニメーションの割り当てに使う。
enum AnimationPatternCatalog {
    static let all: [(id: String, name: String)] = [
        ("P01", "水平プレス"), ("P02", "インクラインプレス"), ("P03", "デクラインプレス"), ("P04", "フライ"),
        ("P05", "プッシュアップ／ディップス"), ("P06", "垂直プレス"), ("P07", "サイドレイズ"), ("P08", "フロントレイズ"),
        ("P09", "リアデルト"), ("P10", "水平ロー"), ("P11", "垂直プル"), ("P12", "ヒンジ"),
        ("P13", "シュラッグ／アップライト"), ("P14", "カール"), ("P15", "エクステンション"), ("P16", "スクワット"),
        ("P17", "レッグプレス"), ("P18", "レッグエクステンション"), ("P19", "レッグカール"), ("P20", "カーフレイズ"),
        ("P21", "ランジ"), ("P22", "ヒップスラスト"), ("P23", "クランチ"), ("P24", "レッグレイズ"),
        ("P25", "プランク"), ("P26", "有酸素・走行"), ("P27", "有酸素・ペダル／漕ぎ"), ("P28", "有酸素・ステップ"),
        ("P29", "有酸素・ロープ"), ("P30", "重量上げ"), ("P31", "ストレッチ系"),
    ]

    static func name(of id: String) -> String? { all.first { $0.id == id }?.name }
}

/// 自作種目の入力（S15。作成・編集・別種目としての作成に使う）。
struct CustomExerciseDraft: Equatable {
    var name: String
    var category: BodyPart
    var tool: ExerciseTool
    var partDetail: String
    var recordType: RecordType
    var mets: Double
    var defaultRestSec: Int
    var animationPattern: String

    static let maxNameLength = 40
    static let maxMets: Double = 30

    /// 新規作成の初期値。
    static let blank = CustomExerciseDraft(name: "", category: .chest, tool: .machine, partDetail: "",
                                           recordType: .weightReps, mets: 4, defaultRestSec: 60, animationPattern: "P01")

    /// 既存の種目の値から作る（編集・コピーの初期値）。
    init(_ exercise: Exercise) {
        self.init(name: exercise.name, category: exercise.category, tool: exercise.tool, partDetail: exercise.partDetail,
                  recordType: exercise.recordType, mets: exercise.mets, defaultRestSec: exercise.defaultRestSec,
                  animationPattern: exercise.animationPattern)
    }

    init(name: String, category: BodyPart, tool: ExerciseTool, partDetail: String, recordType: RecordType,
         mets: Double, defaultRestSec: Int, animationPattern: String) {
        self.name = name
        self.category = category
        self.tool = tool
        self.partDetail = partDetail
        self.recordType = recordType
        self.mets = mets
        self.defaultRestSec = defaultRestSec
        self.animationPattern = animationPattern
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 保存できない理由。なければ nil。
    var problem: String? {
        if trimmedName.isEmpty { return "種目名を入力してください" }
        if trimmedName.count > Self.maxNameLength { return "種目名は\(Self.maxNameLength)文字までです" }
        if !mets.isFinite || mets < 0 || mets > Self.maxMets { return "METs は0〜\(Int(Self.maxMets))で入力してください" }
        if !RestOptions.seconds.contains(defaultRestSec) { return "休憩時間を選んでください" }
        if AnimationPatternCatalog.name(of: animationPattern) == nil { return "動作パターンを選んでください" }
        return nil
    }
}

/// 自作種目の更新の結果。
enum CustomExerciseUpdate: Equatable {
    case updated
    /// 標準種目は編集できない（A案）。
    case notEditable
    /// 記録・ルーティンで使われている種目の記録方式は変えられない（別の種目として作る）。
    case recordTypeLocked
    case invalid(String)
    case saveFailed
}

/// 自作種目の編集が過去の表示に与える影響（保存前に説明する）。
enum CustomExerciseEditImpact: Equatable {
    /// 記録のある種目のカテゴリー（部位）を変えると、過去の記録もその部位として数え直される
    /// （カレンダーの部位ドット・部位フィルタ・月の集計、ホームの休息リングなど）。
    case categoryChangesHistory(from: BodyPart, to: BodyPart, records: Int)

    /// 保存前に出す説明。
    var message: String {
        switch self {
        case let .categoryChangesHistory(from, to, records):
            return "この種目には記録が\(records)件あります。カテゴリーを「\(from.displayName)」から「\(to.displayName)」に変えると、"
                + "過去の記録も「\(to.displayName)」として数え直されます（カレンダーの部位ドット・部位の絞り込み・月の集計、ホームの休息リングなど）。"
                + "過去の表示をそのまま残したいときは、「別の種目として作成」で新しい種目を作ってください。"
        }
    }
}

/// 自作種目の編集を保存した結果。
enum CustomExerciseEditSave: Equatable {
    case saved
    /// 過去の表示が変わるので、確かめてから保存する（まだ保存していない）。
    case needsConfirmation([CustomExerciseEditImpact])
    /// 記録の件数を読めず、影響を確かめられなかった（保存していない）。
    case checkFailed
    /// 保存しなかった（理由つき）。
    case notSaved(CustomExerciseUpdate)
}

/// METs の入力。開いたときの値は丸めずに保ち、ユーザーが書き換えたときだけ入力を読む（改名だけで値が変わらない）。
enum MetsInput {
    /// 表示用（小数第4位まで、末尾の0は付けない。例: 4.25 → "4.25"、6 → "6"）。
    static func text(_ value: Double) -> String { NumberText.trimmed(value, fractionDigits: 4) }

    /// 保存に使う値。書き換えていなければ元の値をそのまま、書き換えていれば入力を読む（読めなければ nil）。
    static func resolve(original: Double, text: String, edited: Bool) -> Double? {
        guard edited else { return original }
        return Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}

/// S15 メニュー（SPEC.md §3 S15、本人確定の A案）。
/// - 編集できるのは自作種目だけ。標準種目はお気に入り・非表示・自作へのコピーができる
/// - 記録やルーティンで使われている種目の記録方式は固定。変えるときは別の種目として作る（過去の記録を守る）
extension WorkoutStore {

    /// 記録方式を変えられないか（トレーニングの記録やルーティンで1回でも使われている）。
    func isRecordTypeLocked(_ exercise: Exercise) throws -> Bool {
        let id = exercise.id
        let inWorkouts = try context.fetchCount(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == id }))
        if inWorkouts > 0 { return true }
        let inRoutines = try context.fetchCount(FetchDescriptor<RoutineExercise>(predicate: #Predicate { $0.exerciseId == id }))
        return inRoutines > 0
    }

    /// 種目を使ったトレーニングの記録の件数（ルーティンは含めない）。
    func recordCount(of exercise: Exercise) throws -> Int {
        let id = exercise.id
        return try context.fetchCount(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.exerciseId == id }))
    }

    /// 自作種目を draft で保存したときの、過去の表示への影響（なければ空）。記録の件数を読めなければ投げる。
    /// count は記録の件数の読み方（テストで失敗を起こすため差し替える）。
    func editImpacts(of exercise: Exercise, with draft: CustomExerciseDraft,
                     count: ((Exercise) throws -> Int)? = nil) throws -> [CustomExerciseEditImpact] {
        guard exercise.isCustom, draft.category != exercise.category else { return [] }
        let records = try (count ?? { try recordCount(of: $0) })(exercise)
        return records > 0 ? [.categoryChangesHistory(from: exercise.category, to: draft.category, records: records)] : []
    }

    /// 自作種目の編集を保存する。過去の表示が変わる編集は、確かめてから（confirmed）保存する。
    /// 影響を調べられなかったときは、影響なしとは扱わずに保存しない（入力と元のデータはそのまま、再試行できる）。
    func saveCustomExerciseEdit(_ exercise: Exercise, with draft: CustomExerciseDraft, confirmed: Bool,
                                count: ((Exercise) throws -> Int)? = nil) -> CustomExerciseEditSave {
        if !confirmed {
            let impacts: [CustomExerciseEditImpact]
            do {
                impacts = try editImpacts(of: exercise, with: draft, count: count)
            } catch {
                return .checkFailed
            }
            if !impacts.isEmpty { return .needsConfirmation(impacts) }
        }
        let result = updateCustomExerciseAndSave(exercise, with: draft)
        return result == .updated ? .saved : .notSaved(result)
    }

    /// 自作種目を作って保存する（メニューの末尾）。入力が正しくない・保存に失敗したら nil。
    func createCustomExerciseAndSave(_ draft: CustomExerciseDraft) -> Exercise? {
        guard draft.problem == nil else { return nil }
        var created: Exercise?
        let ok = performIsolated {
            let last = try context.fetch(FetchDescriptor<Exercise>()).map(\.sortOrder).max() ?? -1
            let exercise = Exercise(catalogId: Self.customCatalogId(), name: draft.trimmedName, category: draft.category,
                                    tool: draft.tool, partDetail: draft.partDetail.trimmingCharacters(in: .whitespaces),
                                    recordType: draft.recordType, mets: draft.mets, isCustom: true,
                                    defaultRestSec: draft.defaultRestSec, sortOrder: last + 1,
                                    animationPattern: draft.animationPattern)
            context.insert(exercise)
            created = exercise
        }
        return ok ? created : nil
    }

    /// 自作種目を更新して保存する。標準種目は変えない。記録・ルーティンで使われていれば記録方式は変えない。
    func updateCustomExerciseAndSave(_ exercise: Exercise, with draft: CustomExerciseDraft) -> CustomExerciseUpdate {
        guard exercise.isCustom else { return .notEditable }
        if let problem = draft.problem { return .invalid(problem) }
        if draft.recordType != exercise.recordType {
            guard let locked = try? isRecordTypeLocked(exercise) else { return .saveFailed }
            if locked { return .recordTypeLocked }
        }
        let old = CustomExerciseDraft(exercise)
        let ok = performReverting({
            Self.apply(draft, to: exercise)
        }, revert: {
            Self.apply(old, to: exercise)
        })
        return ok ? .updated : .saveFailed
    }

    /// 標準種目（や自作種目）を自作種目としてコピーして保存する。元の種目と過去の記録はそのまま。失敗したら nil。
    func copyToCustomAndSave(_ exercise: Exercise) -> Exercise? {
        var draft = CustomExerciseDraft(exercise)
        draft.name = Self.customCopyName(of: exercise.name)
        if AnimationPatternCatalog.name(of: draft.animationPattern) == nil { draft.animationPattern = "P01" }
        if !RestOptions.seconds.contains(draft.defaultRestSec) {
            draft.defaultRestSec = RestOptions.seconds.min { abs($0 - exercise.defaultRestSec) < abs($1 - exercise.defaultRestSec) } ?? 60
        }
        draft.mets = min(max(draft.mets.isFinite ? draft.mets : 0, 0), CustomExerciseDraft.maxMets)
        return createCustomExerciseAndSave(draft)
    }

    /// 非表示を解除して保存する（メニューに戻す）。
    func unhideAndSave(_ exercise: Exercise) -> Bool {
        let old = exercise.isHidden
        return performReverting({ exercise.isHidden = false }, revert: { exercise.isHidden = old })
    }

    /// コピー名（例: ベンチプレス → ベンチプレス（自作））。
    static func customCopyName(of name: String) -> String {
        String("\(name)（自作）".prefix(CustomExerciseDraft.maxNameLength))
    }

    /// 自作種目のカタログID（標準の E001 などと重ならない）。アニメーション素材はまだないので準備中の表示になる。
    static func customCatalogId() -> String {
        "CUSTOM-\(UUID().uuidString.prefix(8))"
    }

    private static func apply(_ draft: CustomExerciseDraft, to exercise: Exercise) {
        exercise.name = draft.trimmedName
        exercise.category = draft.category
        exercise.tool = draft.tool
        exercise.partDetail = draft.partDetail.trimmingCharacters(in: .whitespaces)
        exercise.recordType = draft.recordType
        exercise.mets = draft.mets
        exercise.defaultRestSec = draft.defaultRestSec
        exercise.animationPattern = draft.animationPattern
    }
}

/// S15 の絞り込み（S06 と同じ検索・部位に、自作・非表示の切り替えを足す）。
enum MenuListFilter: Equatable {
    case all
    case favorites
    case custom
    case hidden

    func apply(_ exercises: [Exercise], search: String, category: BodyPart?) -> [Exercise] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return exercises.filter { exercise in
            switch self {
            case .hidden: guard exercise.isHidden else { return false }
            default: guard !exercise.isHidden else { return false }
            }
            if self == .favorites, !exercise.isFavorite { return false }
            if self == .custom, !exercise.isCustom { return false }
            if let category, exercise.category != category { return false }
            if !query.isEmpty, !exercise.name.localizedCaseInsensitiveContains(query) { return false }
            return true
        }
    }
}
