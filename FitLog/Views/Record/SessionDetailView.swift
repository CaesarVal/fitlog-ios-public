import SwiftUI
import SwiftData

/// S13 記録詳細（完了後。SPEC.md §3 S13）。
/// ヘッダーに全体ボリュームと総消費カロリー、種目ごとに総ボリューム＋前回比（赤字）、
/// 休憩時間、読み取り専用のセット明細。下部に「シェア」「記録修正」。
struct SessionDetailView: View {
    let sessionId: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigator.self) private var navigator
    @State private var summary: SessionSummary?
    @State private var session: WorkoutSession?
    @State private var loadFailed = false

    var body: some View {
        VStack(spacing: 0) {
            if loadFailed {
                LoadFailedView(retry: load)
            } else if let session, let summary {
                ScrollView {
                    VStack(spacing: 16) {
                        totals(summary)
                        ForEach(summary.exercises) { item in
                            ExerciseDetailCard(item: item)
                        }
                    }
                    .padding()
                }
                bottomBar(session: session, summary: summary)
            } else {
                Spacer()
            }
        }
        .background(Theme.background)
        .navigationTitle(session.map { AppRoute.dayTitle($0.date, suffix: " トレーニング") } ?? "記録詳細")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private func load() {
        let store = WorkoutStore(context: modelContext)
        do {
            guard let found = try store.fetchSession(id: sessionId) else {
                navigator.pop()
                return
            }
            summary = try store.summary(of: found)
            session = found
            loadFailed = false
        } catch {
            // 古い集計を残さない（読み直しに失敗したら前の表示も消す）
            summary = nil
            session = nil
            loadFailed = true
        }
    }

    private func totals(_ summary: SessionSummary) -> some View {
        HStack {
            VStack(spacing: 4) {
                Text("全体ボリューム")
                    .font(.caption)
                    .foregroundStyle(Theme.subtext)
                Text("\(SessionText.grouped(summary.totalVolumeKg)) kg")
                    .font(.title2.bold())
                    .foregroundStyle(Theme.text)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            Divider().frame(height: 40)
            VStack(spacing: 4) {
                Text("総消費カロリー")
                    .font(.caption)
                    .foregroundStyle(Theme.subtext)
                Text("約\(SessionText.grouped(summary.totalKcal)) kcal")
                    .font(.title2.bold())
                    .foregroundStyle(Theme.text)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }

    private func bottomBar(session: WorkoutSession, summary: SessionSummary) -> some View {
        HStack(spacing: 12) {
            ShareLink(item: SessionText.shareText(session: session, summary: summary)) {
                Label("シェア", systemImage: "square.and.arrow.up")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.primary)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.primary, lineWidth: 1.5))
            }
            Button { navigator.push(.workout(sessionId: session.id)) } label: {
                Text("記録修正")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.onPrimary)
                    .background(Theme.primary, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        // シェア・記録修正とも、押した瞬間に反応する
        .buttonStyle(.pressable)
        .padding()
        .background(Theme.card)
    }
}

/// 種目1つ分のカード。
private struct ExerciseDetailCard: View {
    let item: ExerciseSummary

    private var recordType: RecordType { item.exercise?.recordType ?? .weightReps }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let exercise = item.exercise {
                    Text(exercise.category.tagCharacter)
                        .font(.caption.bold())
                        .foregroundStyle(exercise.category.textColor)
                        .frame(width: 24, height: 24)
                        .background(exercise.category.color.opacity(Theme.tagBackgroundOpacity), in: RoundedRectangle(cornerRadius: 6))
                }
                Text(item.exercise?.name ?? "（不明な種目）")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
            }
            if recordType == .weightReps {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("総ボリューム \(SessionText.grouped(item.volumeKg)) kg")
                        .font(.subheadline.bold())
                        .foregroundStyle(Theme.text)
                    if let diff = item.volumeDiffKg {
                        // 前回比は赤字（SPEC.md §3 S13）。同じ種目が複数あれば比べた合計を添える
                        Text(SessionText.diffLabel(diff: diff, sessionVolumeKg: item.sessionVolumeKg, volumeKg: item.volumeKg))
                            .font(.subheadline.bold())
                            .foregroundStyle(BodyPart.chest.textColor)
                    }
                }
            }
            Label("休憩 \(TimeFormat.minutesSeconds(item.workoutExercise.restSec))", systemImage: "timer")
                .font(.caption)
                .foregroundStyle(Theme.subtext)
            VStack(spacing: 6) {
                HStack {
                    ForEach(SetColumns.titles(for: recordType), id: \.self) { title in
                        Text(title == "kcal" ? "Kcal" : title).frame(maxWidth: .infinity)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.subtext)
                ForEach(Array(item.sets.enumerated()), id: \.element.id) { index, set in
                    HStack {
                        ForEach(SessionText.cells(for: set, number: index + 1, recordType: recordType), id: \.self) { cell in
                            Text(cell).frame(maxWidth: .infinity)
                        }
                        Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(set.isCompleted ? Theme.accent : Theme.subtext)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(set.isCompleted ? "完了" : "未完了")
                    }
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.text)
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }
}

/// S13 の表示文字列とシェアの文面。
enum SessionText {

    /// 3桁区切りの数値（例: 3,114、52.5）。
    static func grouped(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.maximumFractionDigits = 1
        return formatter.string(from: NSNumber(value: value)) ?? Calculations.formatKg(value)
    }

    /// 前回比の表示。同じ種目がこのセッションに複数あり、合算して比べたときは、
    /// 比べた合計を添える（例: 「+10 kg（同じ種目の合計 110 kg）」）。
    static func diffLabel(diff: Double, sessionVolumeKg: Double, volumeKg: Double) -> String {
        let text = Calculations.formatVolumeDiff(diff)
        guard abs(sessionVolumeKg - volumeKg) > 0.001 else { return text }
        return "\(text)（同じ種目の合計 \(grouped(sessionVolumeKg)) kg）"
    }

    /// セット明細のセル（完了の列を除く）。
    static func cells(for set: WorkoutSet, number: Int, recordType: RecordType) -> [String] {
        switch recordType {
        case .weightReps:
            return ["\(number)", Calculations.formatKg(set.weightKg), "\(set.reps)"]
        case .timeKcal:
            return ["\(number)", TimeFormat.hoursMinutesSeconds(set.durationSec), "\(grouped(set.kcal)) kcal"]
        case .timeOnly:
            return ["\(number)", TimeFormat.hoursMinutesSeconds(set.durationSec)]
        case .repsOnly:
            return ["\(number)", "\(set.reps)"]
        }
    }

    /// シェアする文面（システム共有シートへ渡す。SPEC.md §9）。
    static func shareText(session: WorkoutSession, summary: SessionSummary) -> String {
        var lines = [
            AppRoute.dayTitle(session.date, suffix: " トレーニング"),
            "全体ボリューム \(grouped(summary.totalVolumeKg)) kg ／ 総消費カロリー 約\(grouped(summary.totalKcal)) kcal",
        ]
        for item in summary.exercises {
            let name = item.exercise?.name ?? "（不明な種目）"
            let type = item.exercise?.recordType ?? .weightReps
            let done = item.sets.filter(\.isCompleted)
            switch type {
            case .weightReps:
                lines.append("・\(name) \(done.count)セット \(grouped(item.volumeKg)) kg")
            case .timeKcal:
                let seconds = done.reduce(0) { $0 + $1.durationSec }
                lines.append("・\(name) \(TimeFormat.hoursMinutesSeconds(seconds)) \(grouped(item.kcal)) kcal")
            case .timeOnly:
                let seconds = done.reduce(0) { $0 + $1.durationSec }
                lines.append("・\(name) \(TimeFormat.hoursMinutesSeconds(seconds))")
            case .repsOnly:
                lines.append("・\(name) \(done.count)セット \(done.reduce(0) { $0 + $1.reps })回")
            }
        }
        return lines.joined(separator: "\n")
    }
}
