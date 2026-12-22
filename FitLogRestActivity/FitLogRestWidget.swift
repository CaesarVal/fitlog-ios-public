import ActivityKit
import SwiftUI
import WidgetKit

/// トレーニング中のライブアクティビティ（ロック画面・Dynamic Island。2026-12-18 本人要望）。
/// ふだんは今の種目・セット数・種目の進み・経過時間を出し、休憩中は休憩タイマーの表示に切り替える
/// （2026-12-22 本人要望。以前の休憩だけの表示と同じ見た目）。休憩が終わればトレーニングの表示に戻る。
/// 経過時間と休憩の残りはシステムが数える（アプリが裏にいても進む）。
@main
struct FitLogRestWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            Group {
                if let rest = visibleRest(context) {
                    restLockScreen(rest)
                } else {
                    workoutLockScreen(context)
                }
            }
            .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if visibleRest(context) != nil {
                        Label("休憩", systemImage: "timer")
                            .font(.headline)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("トレーニング中", systemImage: "dumbbell")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(context.state.exerciseName ?? "FIT LOG")
                                .font(.headline)
                                .lineLimit(1)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let rest = visibleRest(context) {
                        restCountdown(rest)
                            .font(.title2.bold())
                            .frame(width: 92, alignment: .trailing)
                    } else {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("経過")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            elapsed(context)
                                .font(.title3.bold())
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if visibleRest(context) != nil {
                        Text("トレーニングの休憩中")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(context.state.progressText)
                            .font(.caption)
                    }
                }
            } compactLeading: {
                Image(systemName: visibleRest(context) == nil ? "dumbbell" : "timer")
                    .accessibilityLabel(visibleRest(context) == nil ? "トレーニング中" : "休憩中")
            } compactTrailing: {
                Group {
                    if let rest = visibleRest(context) {
                        restCountdown(rest)
                    } else {
                        elapsed(context)
                    }
                }
                .font(.caption2.weight(.semibold))
                .frame(maxWidth: 52, alignment: .trailing)
            } minimal: {
                Group {
                    if let rest = visibleRest(context) {
                        restCountdown(rest)
                    } else {
                        Image(systemName: "dumbbell")
                    }
                }
                .font(.system(size: 8, weight: .semibold))
                .frame(width: 28)
            }
        }
    }

    /// 休憩中のロック画面（以前の休憩タイマーの表示と同じ）。
    private func restLockScreen(_ rest: ClosedRange<Date>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "timer")
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("FIT LOG")
                    .font(.caption)
                Text("休憩タイマー")
                    .font(.headline)
            }
            Spacer()
            restCountdown(rest)
                .font(.title2.bold())
                .frame(width: 90, alignment: .trailing)
        }
    }

    /// 休憩していないときのロック画面（今の種目・セット・経過時間）。
    private func workoutLockScreen(_ context: ActivityViewContext<WorkoutActivityAttributes>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "dumbbell")
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("FIT LOG・トレーニング中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(context.state.exerciseName ?? "種目を追加してください")
                    .font(.headline)
                    .lineLimit(1)
                Text(context.state.progressText)
                    .font(.caption)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("経過")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                elapsed(context)
                    .font(.title2.bold())
            }
            .frame(minWidth: 90, alignment: .trailing)
        }
    }

    /// 表示に出す休憩の範囲（休憩中だけ。休憩の終了時刻を表示の期限にしてあるので、終われば外れる）。
    private func visibleRest(_ context: ActivityViewContext<WorkoutActivityAttributes>) -> ClosedRange<Date>? {
        context.state.visibleRestRange(isStale: context.isStale, now: Date())
    }

    /// 経過時間（開始時刻から数え上げる）。
    private func elapsed(_ context: ActivityViewContext<WorkoutActivityAttributes>) -> some View {
        Text(context.attributes.startedAt, style: .timer)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .multilineTextAlignment(.trailing)
    }

    /// 休憩の残り（休憩タイマーと同じ終了時刻まで数え下げる。終わったら休憩の表示ごと外れる）。
    private func restCountdown(_ range: ClosedRange<Date>) -> some View {
        Text(timerInterval: range, countsDown: true, showsHours: false)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .multilineTextAlignment(.trailing)
    }
}
