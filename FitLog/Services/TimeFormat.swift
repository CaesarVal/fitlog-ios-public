import Foundation

/// 時間の表示と入力（SPEC.md §3 S08/S09/S13）。
enum TimeFormat {

    /// 休憩タイマーの表示「01:00」（分:秒、分は2桁）。
    static func minutesSeconds(_ seconds: Int) -> String {
        let value = max(0, seconds)
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    /// 入力できる時間の上限（99:59:59）。
    static let maxSeconds = 99 * 3600 + 59 * 60 + 59

    /// 有酸素の時間「00:15:00」（時:分:秒）。
    static func hoursMinutesSeconds(_ seconds: Int) -> String {
        let value = max(0, seconds)
        return String(format: "%02d:%02d:%02d", value / 3600, (value % 3600) / 60, value % 60)
    }

    /// 入力の読み取り。「15」は15分、「15:30」は15分30秒、「1:15:00」は1時間15分。
    /// 「:」の後ろ（分・秒）は2桁ちょうど。「10:7」のような入力途中の形は読めないものとして nil。
    static func parseDuration(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        guard parts.dropFirst().allSatisfy({ $0.count == 2 }) else { return nil }
        let numbers = parts.map { Int($0) }
        guard numbers.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        let values = numbers.compactMap { $0 }
        // 上限は 99:59:59（表示が時2桁のため）。大きな数の貼り付けで桁あふれしないよう、掛ける前に範囲を見る。
        let seconds: Int
        switch values.count {
        case 1:
            guard values[0] <= maxSeconds / 60 else { return nil }
            seconds = values[0] * 60
        case 2:
            guard values[0] <= maxSeconds / 60, values[1] < 60 else { return nil }
            seconds = values[0] * 60 + values[1]
        default:
            guard values[0] <= 99, values[1] < 60, values[2] < 60 else { return nil }
            seconds = values[0] * 3600 + values[1] * 60 + values[2]
        }
        return seconds <= maxSeconds ? seconds : nil
    }
}

/// 休憩タイマー（SPEC.md §8）。セットの完了で始まり、残り時間を数える。
/// 終了時の通知・アラーム音は RestTimerController がまとめて予約する。
@Observable
final class RestTimer {
    private(set) var endDate: Date?
    private(set) var durationSec: Int = 0
    /// 最後に始めた・調整した時刻。表示に使う「今」はこれより前にしない
    /// （画面の描き直しが少し前の時刻で行われても、残りを多く見せない）。
    private(set) var changedAt: Date?

    /// 休憩を始める（同じタイマーが動いていれば始め直す）。
    func start(seconds: Int, now: Date = Date()) {
        durationSec = max(0, seconds)
        endDate = now.addingTimeInterval(TimeInterval(durationSec))
        changedAt = now
    }

    /// 今回の休憩だけ残り時間を増減する（種目の休憩時間の設定は変えない）。残りは 0 未満にしない。
    /// 動いていなければ何もしない。変えたあとの残り秒数を返す。
    @discardableResult
    func adjust(by seconds: Int, now: Date = Date()) -> Int? {
        guard let endDate, endDate > now else { return remaining(now: now) }
        let newEnd = max(now, endDate.addingTimeInterval(TimeInterval(seconds)))
        self.endDate = newEnd
        changedAt = now
        return remaining(now: now)
    }

    /// 休憩中（残りが 0 より大きい）か。
    func isRunning(now: Date = Date()) -> Bool {
        (remaining(now: now) ?? 0) > 0
    }

    func stop() {
        endDate = nil
        changedAt = nil
    }

    /// 画面に出す残り秒数（下部バー・拡大表示）。
    /// 描き直しの時刻（TimelineView の context.date）は、開始や調整より少し前のことがある。
    /// そのまま使うと 120 秒の休憩が 120.6 秒残りと計算され、切り上げで 02:01 と出てしまう。
    /// そこで、描き直しの時刻・実際の今の時刻・最後に始めた／調整した時刻のうち最も新しいものを「今」とする。
    /// 終了時刻そのもの（通知・アラーム音の時刻）は変えない。満了までは 0 にならない（切り上げ）。
    func displayRemaining(drawnAt: Date, now: Date = Date()) -> Int? {
        var reference = max(drawnAt, now)
        if let changedAt { reference = max(reference, changedAt) }
        return remaining(now: reference)
    }

    /// 残り秒数。動いていなければ nil、時間が来たら 0。
    func remaining(now: Date = Date()) -> Int? {
        guard let endDate else { return nil }
        return max(0, Int(endDate.timeIntervalSince(now).rounded(.up)))
    }
}
