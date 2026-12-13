import Foundation
import SwiftData

// MARK: - Enums (SPEC.md §5)

/// 部位（全10種）。SPEC.md §5 / S21 の確定リスト。
enum BodyPart: String, Codable, CaseIterable {
    case chest, back, shoulder, biceps, triceps, legs, abs, cardio, weightlifting, other

    var displayName: String {
        switch self {
        case .chest: return "胸"
        case .back: return "背中"
        case .shoulder: return "肩"
        case .biceps: return "二頭・前腕"
        case .triceps: return "三頭"
        case .legs: return "脚"
        case .abs: return "腹筋"
        case .cardio: return "有酸素"
        case .weightlifting: return "重量上げ"
        case .other: return "他"
        }
    }

    /// 部位タグの1文字（SPEC.md §4）。
    var tagCharacter: String {
        switch self {
        case .chest: return "胸"
        case .back: return "背"
        case .shoulder: return "肩"
        case .biceps: return "二"
        case .triceps: return "三"
        case .legs: return "脚"
        case .abs: return "腹"
        case .cardio: return "有"
        case .weightlifting: return "重"
        case .other: return "他"
        }
    }
}

enum ExerciseTool: String, Codable, CaseIterable {
    case machine, barbell, dumbbell, cable, bodyweight, cardioMachine, other

    var displayName: String {
        switch self {
        case .machine: return "マシン"
        case .barbell: return "バーベル"
        case .dumbbell: return "ダンベル"
        case .cable: return "ケーブル"
        case .bodyweight: return "自重"
        case .cardioMachine: return "有酸素マシン"
        case .other: return "その他"
        }
    }
}

enum RecordType: String, Codable, CaseIterable {
    case weightReps   // 重さ／回数
    case timeKcal     // 時間／kcal
    case timeOnly     // 時間のみ
    case repsOnly     // 回数のみ

    var displayName: String {
        switch self {
        case .weightReps: return "重さ／回数"
        case .timeKcal: return "時間／kcal"
        case .timeOnly: return "時間のみ"
        case .repsOnly: return "回数のみ"
        }
    }
}

enum ActivityLevel: String, Codable, CaseIterable {
    case sedentary, normal, active

    var displayName: String {
        switch self {
        case .sedentary: return "非活動的"
        case .normal: return "普通"
        case .active: return "活動的"
        }
    }
}

enum TrainingHistory: String, Codable, CaseIterable {
    case firstTime
    case underHalfYear
    case aboutOneYear
    case aboutTwoYears
    case threeYearsOrMore

    var displayName: String {
        switch self {
        case .firstTime: return "初めて"
        case .underHalfYear: return "半年未満"
        case .aboutOneYear: return "1年程度"
        case .aboutTwoYears: return "2年程度"
        case .threeYearsOrMore: return "3年以上"
        }
    }
}

enum ExercisePurpose: String, Codable, CaseIterable {
    case diet, exerciseShortage, health, bulkup, other

    var displayName: String {
        switch self {
        case .diet: return "ダイエット"
        case .exerciseShortage: return "運動不足の解消"
        case .health: return "健康維持"
        case .bulkup: return "バルクアップ"
        case .other: return "その他"
        }
    }
}

/// カラダ記録のフェーズ（SPEC.md §5 DayPhase）。D = ダイエット、B = バルクアップ。
enum DayPhaseKind: String, Codable {
    case diet, bulkup

    var displayName: String {
        switch self {
        case .diet: return "ダイエット"
        case .bulkup: return "バルクアップ"
        }
    }
}

enum SessionStatus: String, Codable {
    case planned, inProgress, completed
}

enum DashboardCardType: String, Codable, CaseIterable {
    case weightGraph, weeklyTime, restRings

    var displayName: String {
        switch self {
        case .weightGraph: return "体重グラフ"
        case .weeklyTime: return "週のトレーニング時間"
        case .restRings: return "部位ごとの休息期間"
        }
    }
}

// MARK: - Exercise（種目マスタ）

@Model
final class Exercise {
    @Attribute(.unique) var id: UUID
    var catalogId: String      // catalog.csv の ID（E001 等）
    var name: String
    var category: BodyPart
    var tool: ExerciseTool
    var partDetail: String     // 筋肉名（例: 上腕三頭筋）
    var recordType: RecordType
    var recordMethod: String   // 記録方式（SPEC.md §5。詳細は未定義のため文字列で保持）
    var mets: Double
    var isFavorite: Bool
    var isCustom: Bool
    var isHidden: Bool
    var defaultRestSec: Int
    var thumbnailAsset: String?
    var animationAsset: String?
    var sortOrder: Int
    // カタログ由来の付帯情報（SPEC.md §7.1 のアニメーション・テンプレート用）
    var animationPattern: String  // 動作パターン ID（P01 等）
    var refVideo: String?         // フォーム参考動画（YouTube Shorts）の URL

    init(
        id: UUID = UUID(),
        catalogId: String,
        name: String,
        category: BodyPart,
        tool: ExerciseTool,
        partDetail: String,
        recordType: RecordType,
        recordMethod: String = "",
        mets: Double,
        isFavorite: Bool = false,
        isCustom: Bool = false,
        isHidden: Bool = false,
        defaultRestSec: Int = 60,
        thumbnailAsset: String? = nil,
        animationAsset: String? = nil,
        sortOrder: Int = 0,
        animationPattern: String = "",
        refVideo: String? = nil
    ) {
        self.id = id
        self.catalogId = catalogId
        self.name = name
        self.category = category
        self.tool = tool
        self.partDetail = partDetail
        self.recordType = recordType
        self.recordMethod = recordMethod
        self.mets = mets
        self.isFavorite = isFavorite
        self.isCustom = isCustom
        self.isHidden = isHidden
        self.defaultRestSec = defaultRestSec
        self.thumbnailAsset = thumbnailAsset
        self.animationAsset = animationAsset
        self.sortOrder = sortOrder
        self.animationPattern = animationPattern
        self.refVideo = refVideo
    }
}

// MARK: - WorkoutSession（1日のトレーニング）

@Model
final class WorkoutSession {
    @Attribute(.unique) var id: UUID
    var date: Date
    var startedAt: Date?
    var endedAt: Date?
    var memo: String
    var status: SessionStatus

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        memo: String = "",
        status: SessionStatus = .planned
    ) {
        self.id = id
        self.date = date
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.memo = memo
        self.status = status
    }

    /// セッションの合計分数（開始〜終了。未終了の場合は現在まで）。
    var durationMinutes: Int {
        guard let start = startedAt else { return 0 }
        let end = endedAt ?? Date()
        return max(0, Int(end.timeIntervalSince(start) / 60))
    }
}

// MARK: - WorkoutExercise（セッション内の種目）

@Model
final class WorkoutExercise {
    @Attribute(.unique) var id: UUID
    var sessionId: UUID
    var exerciseId: UUID
    var order: Int
    var restSec: Int
    var memo: String
    var supersetGroupId: UUID?

    init(
        id: UUID = UUID(),
        sessionId: UUID,
        exerciseId: UUID,
        order: Int,
        restSec: Int = 60,
        memo: String = "",
        supersetGroupId: UUID? = nil
    ) {
        self.id = id
        self.sessionId = sessionId
        self.exerciseId = exerciseId
        self.order = order
        self.restSec = restSec
        self.memo = memo
        self.supersetGroupId = supersetGroupId
    }
}

// MARK: - WorkoutSet

@Model
final class WorkoutSet {
    @Attribute(.unique) var id: UUID
    var workoutExerciseId: UUID
    var order: Int
    var weightKg: Double
    var reps: Int
    var durationSec: Int
    var kcal: Double
    var isCompleted: Bool
    /// 完了にした日時（休息の0日目に使う。日をまたいだトレーニングでも完了した日で数える）。
    /// 以前のデータや未完了は nil（その場合はセッションの記録日で数える）。
    var completedAt: Date?

    init(
        id: UUID = UUID(),
        workoutExerciseId: UUID,
        order: Int,
        weightKg: Double = 0,
        reps: Int = 0,
        durationSec: Int = 0,
        kcal: Double = 0,
        isCompleted: Bool = false,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.workoutExerciseId = workoutExerciseId
        self.order = order
        self.weightKg = weightKg
        self.reps = reps
        self.durationSec = durationSec
        self.kcal = kcal
        self.isCompleted = isCompleted
        self.completedAt = isCompleted ? completedAt : nil
    }

    /// 完了を付け外しする（付けたときは日時を残し、外したら消す）。
    func setCompleted(_ done: Bool, at date: Date = Date()) {
        isCompleted = done
        completedAt = done ? date : nil
    }

    /// 入力されていない初期状態か（重さ・回数・時間・kcal がすべて0で未完了）。
    var isBlank: Bool {
        !isCompleted && weightKg == 0 && reps == 0 && durationSec == 0 && kcal == 0
    }

    /// セットのボリューム（重量 × 回数）。SPEC.md §6。
    var volumeKg: Double { weightKg * Double(reps) }

    /// セットの推定1RM（O'Conner式）。SPEC.md §6。
    var estimated1RMKg: Double { Calculations.estimated1RM(weightKg: weightKg, reps: reps) }
}

// MARK: - Routine / RoutineExercise（MYリスト専用）

@Model
final class Routine {
    @Attribute(.unique) var id: UUID
    var name: String
    var order: Int

    init(id: UUID = UUID(), name: String, order: Int = 0) {
        self.id = id
        self.name = name
        self.order = order
    }
}

/// ルーティンの目標セット1件（SPEC.md §5）。
/// 記録タイプごとの意味: weightReps = weightKg×reps、timeKcal = durationSec×kcal、
/// timeOnly = durationSec、repsOnly = reps。使わない項目は nil。
/// 旧形式（weightKg/reps のみ）の JSON も読み込める（欠けた項目は nil）。
struct RoutineTargetSet: Codable, Equatable {
    var weightKg: Double?
    var reps: Int?
    var durationSec: Int?
    var kcal: Double?

    init(
        weightKg: Double? = nil,
        reps: Int? = nil,
        durationSec: Int? = nil,
        kcal: Double? = nil
    ) {
        self.weightKg = weightKg
        self.reps = reps
        self.durationSec = durationSec
        self.kcal = kcal
    }
}

@Model
final class RoutineExercise {
    @Attribute(.unique) var id: UUID
    var routineId: UUID
    var exerciseId: UUID
    var order: Int
    /// 目標セット [RoutineTargetSet] を JSON 文字列で保持する。
    /// SwiftData は構造体の配列を直接保持できないため。
    var setsJSON: String

    init(
        id: UUID = UUID(),
        routineId: UUID,
        exerciseId: UUID,
        order: Int,
        sets: [RoutineTargetSet] = []
    ) {
        self.id = id
        self.routineId = routineId
        self.exerciseId = exerciseId
        self.order = order
        self.setsJSON = Self.encodeSets(sets)
    }

    /// 目標セットを JSON に変換する。nil の項目はキーごと省略される。
    static func encodeSets(_ sets: [RoutineTargetSet]) -> String {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(sets),
              let json = String(data: data, encoding: .utf8) else { return "[]" }
        return json
    }

    /// 目標セットを JSON から読み込む。旧形式（weightKg/reps のみの辞書配列）
    /// も読み込め、欠けた項目は nil になる（SPEC.md §5 の後方互換）。
    /// 1件ずつ読み込むため、形式の崩れた1件があっても、ほかのセットの項目は失われない。
    /// 辞書でない要素（null など）は読み飛ばす。
    var sets: [RoutineTargetSet] {
        guard let data = setsJSON.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return array.compactMap(Self.targetSet(from:))
    }

    /// JSON の1要素から目標セットを作る。数値でない項目は nil とする。
    static func targetSet(from element: Any) -> RoutineTargetSet? {
        guard let dict = element as? [String: Any] else { return nil }
        func number(_ key: String) -> Double? {
            switch dict[key] {
            case let value as NSNumber where CFGetTypeID(value) != CFBooleanGetTypeID():
                return value.doubleValue.isFinite ? value.doubleValue : nil
            case let value as String:
                return Double(value)
            default:
                return nil
            }
        }
        return RoutineTargetSet(
            weightKg: number("weightKg"),
            reps: number("reps").flatMap { Int(exactly: $0.rounded()) },
            durationSec: number("durationSec").flatMap { Int(exactly: $0.rounded()) },
            kcal: number("kcal")
        )
    }
}

// MARK: - UserProfile（マイページ）

@Model
final class UserProfile {
    @Attribute(.unique) var id: UUID
    var heightCm: Double?
    var activityLevel: ActivityLevel
    var trainingHistory: TrainingHistory
    var purpose: ExercisePurpose

    init(
        id: UUID = UUID(),
        heightCm: Double? = nil,
        activityLevel: ActivityLevel = .normal,
        trainingHistory: TrainingHistory = .aboutOneYear,
        purpose: ExercisePurpose = .bulkup
    ) {
        self.id = id
        self.heightCm = heightCm
        self.activityLevel = activityLevel
        self.trainingHistory = trainingHistory
        self.purpose = purpose
    }
}

// MARK: - GoalSettings（マイページの目標設定）

@Model
final class GoalSettings {
    @Attribute(.unique) var id: UUID
    var targetWeightKg: Double?
    var weeklyTargetMinutes: Int?

    init(id: UUID = UUID(), targetWeightKg: Double? = nil, weeklyTargetMinutes: Int? = nil) {
        self.id = id
        self.targetWeightKg = targetWeightKg
        self.weeklyTargetMinutes = weeklyTargetMinutes
    }
}

// MARK: - BodyPartRestSetting（休息期間設定）

@Model
final class BodyPartRestSetting {
    @Attribute(.unique) var id: UUID
    var bodyPart: BodyPart
    var restDays: Int
    var isVisible: Bool
    var order: Int

    init(
        id: UUID = UUID(),
        bodyPart: BodyPart,
        restDays: Int = 1,
        isVisible: Bool = true,
        order: Int = 0
    ) {
        self.id = id
        self.bodyPart = bodyPart
        self.restDays = restDays
        self.isVisible = isVisible
        self.order = order
    }
}

// MARK: - DashboardCardSetting（ダッシュボード設定）

@Model
final class DashboardCardSetting {
    @Attribute(.unique) var id: UUID
    var cardType: DashboardCardType
    var isVisible: Bool
    var order: Int

    init(id: UUID = UUID(), cardType: DashboardCardType, isVisible: Bool = true, order: Int = 0) {
        self.id = id
        self.cardType = cardType
        self.isVisible = isVisible
        self.order = order
    }
}

// MARK: - NotificationSetting（通知設定。本作は休憩タイマーのみ）

@Model
final class NotificationSetting {
    @Attribute(.unique) var id: UUID
    var restTimerEnabled: Bool
    /// セット完了で休憩が始まったら、休憩タイマーを大きく表示する（初期オフ）。
    var restAutoExpand: Bool = false
    /// アラーム音のオン／オフ。nil は未設定（以前からの利用者）で、通知設定（restTimerEnabled）に従う。
    var restAlarmSoundEnabled: Bool? = nil
    /// アプリを開いているときに鳴らすアラーム音の音量（0〜1。端末の音量は変えない）。
    var restAlarmVolume: Double = 0.8

    init(id: UUID = UUID(), restTimerEnabled: Bool = true) {
        self.id = id
        self.restTimerEnabled = restTimerEnabled
    }
}

// MARK: - DayPhase（フェーズ。ヘルスケアにないアプリ側付帯情報）

@Model
final class DayPhase {
    @Attribute(.unique) var id: UUID
    var date: Date
    var phase: DayPhaseKind

    init(id: UUID = UUID(), date: Date, phase: DayPhaseKind) {
        self.id = id
        self.date = date
        self.phase = phase
    }
}
