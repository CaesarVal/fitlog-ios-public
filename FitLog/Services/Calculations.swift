import Foundation

/// SPEC.md §6 の計算仕様。検証式は SPEC.md §6 および受け入れ基準 §13 を参照。
enum Calculations {

    /// 推定1RM（O'Conner式）。検証済み: 9kg×10回 → 11.25kg、35kg×15回 → 48.125kg。
    static func estimated1RM(weightKg: Double, reps: Int) -> Double {
        weightKg * (1 + 0.025 * Double(reps))
    }

    /// 種目ボリューム = Σ（重量 × 回数、完了セットのみ）。
    static func exerciseVolume(sets: [(weightKg: Double, reps: Int, isCompleted: Bool)]) -> Double {
        sets.filter { $0.isCompleted }
            .reduce(0) { $0 + $1.weightKg * Double($1.reps) }
    }

    /// 1セットの最大ボリューム重量（重量 × 回数）の最大値。S10「記録」タブ用。
    static func maxSetVolume(sets: [(weightKg: Double, reps: Int)]) -> Double {
        sets.map { $0.weightKg * Double($0.reps) }.max() ?? 0
    }

    /// 部位の休息日数 = 今日 − その部位を含む最終セッション日（日単位）。
    static func restDaysSince(lastSessionDate: Date?, today: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let last = lastSessionDate else { return nil }
        let startOfToday = calendar.startOfDay(for: today)
        let startOfLast = calendar.startOfDay(for: last)
        return calendar.dateComponents([.day], from: startOfLast, to: startOfToday).day
    }

    /// 週（日曜始まり）の開始日。
    static func startOfWeek(for date: Date = Date()) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1 // 日曜始まり
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: components) ?? date
    }
}

/// 数値の表示（小数の末尾の0は付けない）。
/// 巨大な値・非有限値でも落ちないよう、整数への変換は使わずに文字列で整える。
enum NumberText {
    /// 小数第 fractionDigits 位までに四捨五入して表示する（例: 12345.67 → "12345.67"、40.0 → "40"、48.125 → "48.13"）。
    /// 非有限値は "0"。
    static func trimmed(_ value: Double, fractionDigits: Int) -> String {
        guard value.isFinite else { return "0" }
        let digits = max(0, min(fractionDigits, 6))
        let scale = pow(10, Double(digits))
        // 掛け算で桁あふれしない範囲だけ先に丸める（それより大きい値は小数部を持たない）
        let rounded = abs(value) < 1e15 ? (value * scale).rounded() / scale : value.rounded()
        var text = String(format: "%.\(digits)f", rounded)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }
}

