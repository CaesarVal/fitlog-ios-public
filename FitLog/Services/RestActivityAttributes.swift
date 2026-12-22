import ActivityKit
import Foundation

/// トレーニング中のライブアクティビティ（ロック画面・Dynamic Island。2026-12-18 本人要望）。
/// トレーニングを開始したら出し、終了したら消す。休憩中は、同じ表示を休憩タイマーの見た目に切り替える
/// （ロック画面に表示を2つ並べない）。経過時間と休憩の残りはシステムが数えるので、アプリが裏にいても進む。
/// このファイルはアプリ本体とウィジェット拡張（FitLogRestActivity）の両方に入る。
struct WorkoutActivityAttributes: ActivityAttributes {
    /// どのトレーニングの表示か（別の記録の表示を見分けて消すため）
    let sessionId: UUID
    /// トレーニングを開始した時刻（経過時間の起点）
    let startedAt: Date

    struct ContentState: Codable, Hashable {
        /// 今の種目（完了していないセットがある最初の種目。全部終わっていれば最後の種目）
        var exerciseName: String?
        /// 今の種目が何番目か（1から。種目がなければ0）
        var exerciseNumber: Int
        var exerciseCount: Int
        /// 今の種目の完了セット数と全セット数
        var completedSets: Int
        var totalSets: Int
        /// 休憩中なら、休憩を始めた時刻と終わる時刻（休憩タイマーと同じ終了時刻）
        var restStartsAt: Date?
        var restEndsAt: Date?

        /// 休憩の残りを数える範囲。休憩中でなければ nil。
        var restRange: ClosedRange<Date>? {
            guard let restStartsAt, let restEndsAt else { return nil }
            return restStartsAt...max(restStartsAt, restEndsAt)
        }

        /// 表示に出す休憩の範囲。休憩の終了時刻を過ぎた・表示の期限を過ぎた（isStale）ときは出さない。
        /// アプリが裏で止まって休憩の終わりを書き換えられなくても、休憩中だけ残り時間を出すため。
        func visibleRestRange(isStale: Bool, now: Date) -> ClosedRange<Date>? {
            guard !isStale, let range = restRange, range.upperBound > now else { return nil }
            return range
        }

        /// 「セット 2/4・種目 1/3」のような行。
        var progressText: String {
            guard exerciseCount > 0 else { return "種目がありません" }
            return "セット \(completedSets)/\(totalSets)・種目 \(exerciseNumber)/\(exerciseCount)"
        }
    }
}

/// 以前の版の休憩だけのライブアクティビティ。表示はもう出さない。
/// 更新前の版が残した表示を、起動時に消すためだけに型を残す。
struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let startsAt: Date
        let endsAt: Date

        var countdown: ClosedRange<Date> { startsAt...max(startsAt, endsAt) }
    }
}
