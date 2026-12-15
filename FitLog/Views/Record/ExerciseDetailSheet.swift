import SwiftUI
import SwiftData
import AVKit
import Charts

/// S10 種目詳細モーダル（SPEC.md §3 S10）。タブ3つ: 内容／記録／設定。
/// 左上の星でお気に入りを切り替える。
struct ExerciseDetailSheet: View {
    @Bindable var exercise: Exercise
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.content
    @State private var saveError: String?

    enum Tab: String, CaseIterable {
        case content = "内容"
        case records = "記録"
        case settings = "設定"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("タブ", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                ScrollView {
                    switch tab {
                    case .content: ExerciseContentTab(exercise: exercise)
                    case .records: ExerciseRecordsTab(exercise: exercise)
                    case .settings: ExerciseSettingsTab(exercise: exercise, onClose: { dismiss() }, onError: { saveError = $0 })
                    }
                }
            }
            .padding(.top, 8)
            .background(Theme.background)
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        if !WorkoutStore(context: modelContext).toggleFavoriteAndSave(exercise) {
                            saveError = "お気に入りを保存できませんでした。もう一度お試しください。"
                        }
                    } label: {
                        Image(systemName: exercise.isFavorite ? "star.fill" : "star")
                            .foregroundStyle(exercise.isFavorite ? Theme.accent : Theme.subtext)
                    }
                    .accessibilityLabel(exercise.isFavorite ? "お気に入りを外す" : "お気に入りに追加")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("閉じる")
                }
            }
            .alert("保存できませんでした", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }
    }
}

// MARK: - 内容

/// 1ページ目=ループアニメーション、2ページ目=その静止画。下に ツール｜タイプ。
private struct ExerciseContentTab: View {
    let exercise: Exercise

    var body: some View {
        VStack(spacing: 16) {
            TabView {
                AnimationPage(catalogId: exercise.catalogId)
                StillPage(catalogId: exercise.catalogId)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .frame(height: 300)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))

            HStack {
                infoBox(title: "ツール", value: exercise.tool.displayName)
                Divider()
                infoBox(title: "タイプ", value: exercise.recordType.displayName)
            }
            .padding()
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        }
        .padding()
    }

    private func infoBox(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.subtext)
            Text(value).font(.subheadline.bold()).foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity)
    }
}

/// ループ動画。素材がまだ同梱されていなければ案内を出す。
/// 静止画のページから戻ったときは、同じプレイヤーで再生を再開する（AnimationPlayback）。
private struct AnimationPage: View {
    @State private var playback: AnimationPlayback

    init(catalogId: String) {
        _playback = State(initialValue: AnimationPlayback(catalogId: catalogId))
    }

    var body: some View {
        Group {
            if let video = playback.player as? LoopingVideo {
                // 再生コントロールのない表示だけの層（AVPlayerViewController は音の設定を変えることがあるため使わない）
                PlayerLayerView(player: video.player)
            } else {
                AssetPlaceholder(text: "アニメーションは準備中です")
            }
        }
        .onAppear { playback.appear() }
        .onDisappear { playback.disappear() }
    }
}

/// 動画を表示するだけの層。再生コントロールも音の設定も持たない。
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

/// 静止画。
private struct StillPage: View {
    let catalogId: String

    var body: some View {
        if let url = AnimationAssets.stillImageURL(for: catalogId),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        } else {
            AssetPlaceholder(text: "静止画は準備中です")
        }
    }
}

private struct AssetPlaceholder: View {
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 48))
                .foregroundStyle(Theme.subtext.opacity(0.5))
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.subtext)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 記録

/// 最高記録ボックス、トレーニング分析（グラフ／履歴）。
private struct ExerciseRecordsTab: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var modelContext
    @State private var stats: ExerciseStats?
    @State private var loadFailed = false
    @State private var showGraph = true
    /// 日付ナビで見ている日（stats.days の添字。最初は最新の日）。
    @State private var dayIndex = 0

    var body: some View {
        VStack(spacing: 16) {
            if loadFailed {
                LoadFailedView(retry: reload)
            } else if let stats {
                bestBox(stats)
                Picker("表示", selection: $showGraph) {
                    Text("グラフ").tag(true)
                    Text("履歴").tag(false)
                }
                .pickerStyle(.segmented)
                if stats.days.isEmpty {
                    Text("まだ完了した記録がありません")
                        .font(.subheadline)
                        .foregroundStyle(Theme.subtext)
                        .padding(.top, 20)
                } else {
                    let index = min(max(dayIndex, 0), stats.days.count - 1)
                    dayNavigator(stats, index: index)
                    if showGraph {
                        graph(stats)
                    } else {
                        dayDetail(stats.days[index])
                    }
                }
            }
        }
        .padding()
        .onAppear(perform: reload)
    }

    private func reload() {
        do {
            let loaded = try WorkoutStore(context: modelContext).exerciseStats(exerciseId: exercise.id)
            stats = loaded
            dayIndex = max(loaded.days.count - 1, 0)
            loadFailed = false
        } catch {
            stats = nil
            loadFailed = true
        }
    }

    private func bestBox(_ stats: ExerciseStats) -> some View {
        HStack {
            best("最大RM", stats.bestRM)
            Divider()
            best("最大重量", stats.bestWeight)
            Divider()
            best("最大ボリューム", stats.bestSetVolume)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func best(_ title: String, _ value: Double) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.subtext)
            Text("\(ExerciseText.kg(value)) kg").font(.subheadline.bold()).foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity)
    }

    /// 日付軸で2系列（最大RM=緑・左軸、最大ボリューム=橙・右軸）。右軸は最大RMの目盛りに合わせて縮めて描く。
    private func graph(_ stats: ExerciseStats) -> some View {
        let scale = ExerciseChartScale(days: stats.days)
        return Chart {
            ForEach(stats.days) { day in
                LineMark(x: .value("日付", day.date), y: .value("kg", day.maxRM))
                    .foregroundStyle(by: .value("系列", "最大RM"))
                    .symbol(by: .value("系列", "最大RM"))
                LineMark(x: .value("日付", day.date), y: .value("kg", scale.toLeft(day.maxSetVolume)))
                    .foregroundStyle(by: .value("系列", "最大ボリューム"))
                    .symbol(by: .value("系列", "最大ボリューム"))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading)
            AxisMarks(position: .trailing) { value in
                AxisGridLine().foregroundStyle(.clear)
                AxisValueLabel {
                    if let left = value.as(Double.self) {
                        Text(ExerciseText.kg(scale.toRight(left)))
                    }
                }
            }
        }
        .chartForegroundStyleScale(["最大RM": Theme.restReached, "最大ボリューム": Theme.restOver])
        .frame(height: 220)
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    /// 日付ナビ（＜ で過去日へ）と、その日の総ボリューム／消費カロリー。
    private func dayNavigator(_ stats: ExerciseStats, index: Int) -> some View {
        let day = stats.days[index]
        return VStack(spacing: 6) {
            HStack {
                Button { dayIndex = index - 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(index == 0)
                    .accessibilityLabel("前の記録")
                Spacer()
                Text(HistoryText.date(day.date))
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(Theme.text)
                Spacer()
                Button { dayIndex = index + 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(index >= stats.days.count - 1)
                    .accessibilityLabel("次の記録")
            }
            .tint(Theme.primary)
            Text("総ボリューム \(ExerciseText.kg(day.volumeKg)) kg ／ 消費カロリー \(Int(day.kcal.rounded())) kcal")
                .font(.caption)
                .foregroundStyle(Theme.subtext)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    /// その日のセット明細。
    private func dayDetail(_ day: ExerciseDayRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(day.sets.sorted { $0.order < $1.order }.enumerated()), id: \.element.id) { offset, set in
                Text("\(offset + 1)  \(HistoryText.setLine(set, recordType: day.recordType))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - 設定

/// 種目マスタの属性一覧と、「データを移行する」「メニューリストから非表示にする」。
private struct ExerciseSettingsTab: View {
    let exercise: Exercise
    let onClose: () -> Void
    let onError: (String) -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var confirmHide = false
    @State private var showMigrate = false

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 0) {
                row("カテゴリー", exercise.category.displayName)
                row("ツール", exercise.tool.displayName)
                row("パーツ", exercise.partDetail.isEmpty ? "—" : exercise.partDetail)
                row("タイプ", exercise.recordType.displayName)
                row("記録方式", exercise.recordMethod.isEmpty ? "—" : exercise.recordMethod)
                row("METs", String(format: "%.1f", exercise.mets))
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))

            Button("データを移行する") { showMigrate = true }
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.primary, lineWidth: 1.5))
                .tint(Theme.primary)
            Button("メニューリストから非表示にする", role: .destructive) { confirmHide = true }
                .font(.subheadline.bold())
                .disabled(exercise.isHidden)
        }
        .padding()
        .confirmationDialog("\(exercise.name)をメニューから非表示にしますか？", isPresented: $confirmHide, titleVisibility: .visible) {
            Button("非表示にする", role: .destructive) {
                if WorkoutStore(context: modelContext).hideAndSave(exercise) {
                    onClose()
                } else {
                    onError("非表示にできませんでした。もう一度お試しください。")
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("過去の記録はそのまま残ります。")
        }
        .sheet(isPresented: $showMigrate) {
            MigrateRecordsSheet(source: exercise, onDone: onClose, onError: onError)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            Text(value).foregroundStyle(Theme.restReached)
        }
        .font(.subheadline)
        .padding()
        .overlay(alignment: .bottom) { Divider().padding(.leading) }
    }
}

/// 「データを移行する」：記録を付け替える先の種目を選ぶ（同じ記録タイプの種目だけ）。
private struct MigrateRecordsSheet: View {
    let source: Exercise
    let onDone: () -> Void
    let onError: (String) -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.sortOrder) private var exercises: [Exercise]
    @State private var search = ""
    /// 確認ダイアログに出す移行先と対象範囲（移す記録が1件以上のときだけ）。
    @State private var confirming: (target: Exercise, preview: MigrationPreview)?
    /// 移す記録が0件だったとき（確認ダイアログとは同時に出さない）。
    @State private var nothingToMove = false

    private var candidates: [Exercise] {
        MenuFilter.apply(exercises, search: search, category: nil, favoritesOnly: false)
            .filter { $0.id != source.id && $0.recordType == source.recordType }
    }

    var body: some View {
        NavigationStack {
            List(candidates) { exercise in
                Button { choose(exercise) } label: {
                    HStack {
                        Text(exercise.category.tagCharacter)
                            .font(.caption.bold())
                            .foregroundStyle(exercise.category.textColor)
                        Text(exercise.name).foregroundStyle(Theme.text)
                    }
                }
            }
            .themedListBackground()
            .searchable(text: $search, prompt: "メニューを検索")
            .navigationTitle("移行先の種目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
            .confirmationDialog(
                "\(source.name)の記録を\(confirming?.target.name ?? "")へ移しますか？",
                isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible
            ) {
                Button("移行する（元に戻せません）", role: .destructive) {
                    guard let target = confirming?.target else { return }
                    if WorkoutStore(context: modelContext).migrateRecordsAndSave(from: source, to: target) != nil {
                        dismiss()
                        onDone()
                    } else {
                        onError("記録を移行できませんでした。もう一度お試しください。")
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                if let confirming {
                    Text(MigrationText.message(confirming.preview, source: source.name, target: confirming.target.name))
                }
            }
            .alert("移す記録がありません", isPresented: $nothingToMove) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("\(source.name)の記録はまだありません。")
            }
        }
    }

    /// 移行先を選んだら、対象範囲を数えてから確認を出す。
    private func choose(_ exercise: Exercise) {
        do {
            let preview = try WorkoutStore(context: modelContext).migrationPreview(from: source, to: exercise)
            switch MigrationText.prompt(for: preview) {
            case .confirm:
                nothingToMove = false
                confirming = (exercise, preview)
            case .nothingToMove:
                confirming = nil
                nothingToMove = true
            }
        } catch {
            onError("記録を数えられませんでした。もう一度お試しください。")
        }
    }
}

/// 「データを移行する」の確認文（対象範囲と、移行先にもとからある記録への影響を先に伝える）。
enum MigrationText {
    /// 移行先を選んだあとに出すもの。確認ダイアログと「移す記録がありません」はどちらか一方だけ。
    enum Prompt: Equatable {
        case confirm
        case nothingToMove
    }

    static func prompt(for preview: MigrationPreview) -> Prompt {
        preview.movingItems > 0 ? .confirm : .nothingToMove
    }

    static func message(_ preview: MigrationPreview, source: String, target: String) -> String {
        var lines = ["\(source)の記録\(preview.movingItems)件を\(target)の記録にします。"]
        if preview.movingUnfinished > 0 {
            lines.append("このうち\(preview.movingUnfinished)件は予定・実施中の記録です。")
        }
        if preview.targetExisting > 0 {
            lines.append("\(target)にもとからある記録\(preview.targetExisting)件はそのまま残り、移した記録と区別できなくなります。")
        }
        lines.append("あとで\(target)から\(source)へ移し直すと、\(target)の記録がすべて移るため、この操作は元に戻せません。")
        return lines.joined(separator: "\n")
    }
}

/// S10 の表示文字列と、グラフの右軸の縮尺。
enum ExerciseText {
    /// 重さの表示（例: 48.125 → 48.13、35 → 35）。
    static func kg(_ value: Double) -> String {
        NumberText.trimmed(value, fractionDigits: 2)
    }
}

/// 最大ボリューム（右軸）を最大RM（左軸）の目盛りに縮めて描くための比率。
struct ExerciseChartScale {
    let ratio: Double

    init(days: [ExerciseDayRecord]) {
        let maxRM = days.map(\.maxRM).max() ?? 0
        let maxVolume = days.map(\.maxSetVolume).max() ?? 0
        ratio = (maxRM > 0 && maxVolume > 0) ? maxRM / maxVolume : 1
    }

    func toLeft(_ volume: Double) -> Double { volume * ratio }
    func toRight(_ left: Double) -> Double { left / ratio }
}
