import Foundation
import SwiftData

/// S18 マイページの入力の検証（SPEC.md §3 S18）。読めない・範囲外・小数2桁以上・非有限値は nil（今の値を残す）。
/// 大きな数を貼り付けても型の変換で落ちないよう、文字列から直接読む。
enum ProfileInput {
    static let heightRange: ClosedRange<Double> = 100...250
    static let targetWeightRange: ClosedRange<Double> = 20...300
    static let weeklyMinutesRange: ClosedRange<Int> = 1...6000

    /// 身長（cm）。小数第1位まで。
    static func height(_ text: String) -> Double? { decimal(text, in: heightRange) }

    /// 目標体重（kg）。小数第1位まで。
    static func targetWeight(_ text: String) -> Double? { decimal(text, in: targetWeightRange) }

    /// 週のトレーニング時間（分）。整数だけ。
    static func weeklyMinutes(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 5,
              trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(trimmed), weeklyMinutesRange.contains(value) else { return nil }
        return value
    }

    private static func decimal(_ text: String, in range: ClosedRange<Double>) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, trimmed.count <= 6,
              trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              trimmed.filter({ $0 == "." }).count <= 1,
              let value = Double(trimmed), value.isFinite, range.contains(value) else { return nil }
        let fraction = trimmed.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first ?? ""
        return fraction.count <= 1 ? value : nil
    }
}

/// S18 の表示文字列。
enum ProfileText {
    static let unset = "未設定"

    static func height(_ cm: Double?) -> String {
        cm.map { "\(NumberText.trimmed($0, fractionDigits: 1)) cm" } ?? unset
    }

    static func targetWeight(_ kg: Double?) -> String {
        kg.map { "\(NumberText.trimmed($0, fractionDigits: 1)) kg" } ?? unset
    }

    /// 週のトレーニング時間（例: 3時間30分、45分、2時間）。
    static func weeklyMinutes(_ minutes: Int?) -> String {
        guard let minutes else { return unset }
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest)分" }
        return rest == 0 ? "\(hours)時間" : "\(hours)時間\(rest)分"
    }

    /// 身体活動レベルの説明（SPEC.md §3 S18）。
    static func description(of level: ActivityLevel) -> String {
        switch level {
        case .sedentary: return "座っていることが多く、動く時間は1日1時間未満"
        case .normal: return "通勤・買い物・家事などで1日1〜2時間程度動く"
        case .active: return "立ち仕事などで1日2時間以上動く"
        }
    }
}

/// プロフィール・目標設定を作れなかった。
struct ProfileSaveError: Error {}

/// S18 マイページ（プロフィール・目標設定）。値は1件ずつ（初回起動のシードで作る。なければここで作る）。
/// 週のトレーニング時間はホームの「今週のトレーニング目標」の目標になる。
/// 身長・活動レベル・運動目的・目標体重は保持するだけで、計算には使わない（使い方は未確定。SPEC.md §3 S18）。
extension WorkoutStore {

    /// プロフィール（なければ既定値で作って保存する）。
    func profile() throws -> UserProfile {
        if let existing = try context.fetch(FetchDescriptor<UserProfile>()).first { return existing }
        let created = UserProfile()
        context.insert(created)
        guard save() else {
            context.delete(created)
            throw ProfileSaveError()
        }
        return created
    }

    /// 目標設定（なければ未設定で作って保存する）。
    func goalSettings() throws -> GoalSettings {
        if let existing = try context.fetch(FetchDescriptor<GoalSettings>()).first { return existing }
        let created = GoalSettings()
        context.insert(created)
        guard save() else {
            context.delete(created)
            throw ProfileSaveError()
        }
        return created
    }

    /// 身長を保存する（nil で未設定）。範囲外は保存しない。失敗したら元に戻して false。
    func setHeightAndSave(_ cm: Double?) -> Bool {
        if let cm, !(cm.isFinite && ProfileInput.heightRange.contains(cm)) { return false }
        guard let profile = try? profile() else { return false }
        let old = profile.heightCm
        return performReverting({ profile.heightCm = cm }, revert: { profile.heightCm = old })
    }

    func setActivityLevelAndSave(_ level: ActivityLevel) -> Bool {
        guard let profile = try? profile() else { return false }
        let old = profile.activityLevel
        return performReverting({ profile.activityLevel = level }, revert: { profile.activityLevel = old })
    }

    func setTrainingHistoryAndSave(_ history: TrainingHistory) -> Bool {
        guard let profile = try? profile() else { return false }
        let old = profile.trainingHistory
        return performReverting({ profile.trainingHistory = history }, revert: { profile.trainingHistory = old })
    }

    func setPurposeAndSave(_ purpose: ExercisePurpose) -> Bool {
        guard let profile = try? profile() else { return false }
        let old = profile.purpose
        return performReverting({ profile.purpose = purpose }, revert: { profile.purpose = old })
    }

    /// 目標体重を保存する（nil で未設定）。範囲外は保存しない。
    func setTargetWeightAndSave(_ kg: Double?) -> Bool {
        if let kg, !(kg.isFinite && ProfileInput.targetWeightRange.contains(kg)) { return false }
        guard let goals = try? goalSettings() else { return false }
        let old = goals.targetWeightKg
        return performReverting({ goals.targetWeightKg = kg }, revert: { goals.targetWeightKg = old })
    }

    /// 週のトレーニング時間（分）を保存する（nil で未設定）。ホームの週間目標に反映される。
    func setWeeklyTargetMinutesAndSave(_ minutes: Int?) -> Bool {
        if let minutes, !ProfileInput.weeklyMinutesRange.contains(minutes) { return false }
        guard let goals = try? goalSettings() else { return false }
        let old = goals.weeklyTargetMinutes
        return performReverting({ goals.weeklyTargetMinutes = minutes }, revert: { goals.weeklyTargetMinutes = old })
    }
}
