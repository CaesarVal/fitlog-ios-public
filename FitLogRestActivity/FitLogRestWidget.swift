import ActivityKit
import SwiftUI
import WidgetKit

@main
struct FitLogRestWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "timer")
                    .font(.title2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("FIT LOG")
                        .font(.caption)
                    Text(context.isStale ? "休憩終了" : "休憩タイマー")
                        .font(.headline)
                }
                Spacer()
                countdown(context)
                    .font(.title2.bold())
                    .frame(width: 90, alignment: .trailing)
            }
            .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("休憩", systemImage: "timer")
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(context)
                        .font(.title2.bold())
                        .frame(width: 92, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.isStale ? "次のセットを始めましょう" : "トレーニングの休憩中")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: "timer")
                    .accessibilityLabel("休憩タイマー")
            } compactTrailing: {
                countdown(context)
                    .font(.caption2.weight(.semibold))
                    .frame(width: 39, alignment: .trailing)
            } minimal: {
                countdown(context)
                    .font(.system(size: 8, weight: .semibold))
                    .frame(width: 28)
            }
        }
    }

    private func countdown(_ context: ActivityViewContext<RestActivityAttributes>) -> some View {
        Group {
            if context.isStale {
                Text("0:00")
            } else {
                Text(timerInterval: context.state.countdown, countsDown: true, showsHours: false)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .multilineTextAlignment(.trailing)
    }
}
