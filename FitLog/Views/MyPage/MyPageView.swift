import SwiftUI
import SwiftData

/// S18 マイページ（プロフィール）（SPEC.md §3 S18【確】）。ホーム右上のプロフィールアイコンから開く。
/// 個人データ: 身長／身体活動レベル／トレーニング歴／運動目的。目標設定: 目標体重／週のトレーニング時間。
/// 各行を押すと選択・入力の画面へ。週のトレーニング時間はホームの「今週のトレーニング目標」の目標になる。
/// 右上のギアから設定（S22）を開く。
struct MyPageView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigator.self) private var navigator
    @State private var profile: UserProfile?
    @State private var goals: GoalSettings?
    @State private var loadFailed = false

    var body: some View {
        Group {
            if loadFailed {
                LoadFailedView(retry: reload)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let profile, let goals {
                List {
                    Section("個人データ") {
                        NavigationLink {
                            NumberInputView(title: "身長", unit: "cm", hint: "100〜250 cm（小数第1位まで）",
                                            initial: profile.heightCm, parse: ProfileInput.height,
                                            save: { WorkoutStore(context: modelContext).setHeightAndSave($0) })
                        } label: {
                            row("身長", ProfileText.height(profile.heightCm))
                        }
                        NavigationLink {
                            ChoiceView(title: "身体活動レベル", options: ActivityLevel.allCases, selected: profile.activityLevel,
                                       label: \.displayName, detail: ProfileText.description(of:),
                                       save: { WorkoutStore(context: modelContext).setActivityLevelAndSave($0) })
                        } label: {
                            row("身体活動レベル", profile.activityLevel.displayName)
                        }
                        NavigationLink {
                            ChoiceView(title: "トレーニング歴", options: TrainingHistory.allCases, selected: profile.trainingHistory,
                                       label: \.displayName, detail: nil,
                                       save: { WorkoutStore(context: modelContext).setTrainingHistoryAndSave($0) })
                        } label: {
                            row("トレーニング歴", profile.trainingHistory.displayName)
                        }
                        NavigationLink {
                            ChoiceView(title: "運動目的", options: ExercisePurpose.allCases, selected: profile.purpose,
                                       label: \.displayName, detail: nil,
                                       save: { WorkoutStore(context: modelContext).setPurposeAndSave($0) })
                        } label: {
                            row("運動目的", profile.purpose.displayName)
                        }
                    }
                    Section {
                        NavigationLink {
                            NumberInputView(title: "目標体重", unit: "kg", hint: "20〜300 kg（小数第1位まで）",
                                            initial: goals.targetWeightKg, parse: ProfileInput.targetWeight,
                                            save: { WorkoutStore(context: modelContext).setTargetWeightAndSave($0) })
                        } label: {
                            row("目標体重", ProfileText.targetWeight(goals.targetWeightKg))
                        }
                        NavigationLink {
                            NumberInputView(title: "週のトレーニング時間", unit: "分", hint: "1〜6000 分（例: 180 分 = 3時間）",
                                            initial: goals.weeklyTargetMinutes.map(Double.init),
                                            parse: { ProfileInput.weeklyMinutes($0).map(Double.init) },
                                            display: { ProfileText.weeklyMinutes(Int($0)) },
                                            save: { WorkoutStore(context: modelContext).setWeeklyTargetMinutesAndSave($0.map { Int($0) }) })
                        } label: {
                            row("週のトレーニング時間", ProfileText.weeklyMinutes(goals.weeklyTargetMinutes))
                        }
                    } header: {
                        Text("目標設定")
                    } footer: {
                        Text("週のトレーニング時間は、ホームの「今週のトレーニング目標」の目標になります。")
                    }
                }
                .themedListBackground()
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.background)
        .navigationTitle("マイページ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { navigator.push(.settings) } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("設定")
            }
        }
        .onAppear(perform: reload)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            Text(value).foregroundStyle(value == ProfileText.unset ? Theme.subtext : Theme.text)
        }
    }

    private func reload() {
        let store = WorkoutStore(context: modelContext)
        do {
            profile = try store.profile()
            goals = try store.goalSettings()
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }
}

/// 単一選択の画面（選んでいる行は淡い緑の背景＋緑のチェック。SPEC.md §3 S18）。選んだらすぐ保存して戻る。
struct ChoiceView<Option: Hashable>: View {
    let title: String
    let options: [Option]
    let selected: Option
    let label: (Option) -> String
    let detail: ((Option) -> String)?
    let save: (Option) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saveFailed = false

    var body: some View {
        List(options, id: \.self) { option in
            Button {
                if save(option) { dismiss() } else { saveFailed = true }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label(option)).foregroundStyle(Theme.text)
                        if let detail {
                            Text(detail(option)).font(.caption).foregroundStyle(Theme.subtext)
                        }
                    }
                    Spacer()
                    if option == selected {
                        Image(systemName: "checkmark").foregroundStyle(Theme.primary)
                    }
                }
            }
            .listRowBackground(option == selected ? Theme.primary.opacity(0.12) : nil)
            .accessibilityAddTraits(option == selected ? .isSelected : [])
        }
        .themedListBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
    }
}

/// 数値の入力画面（未設定に戻すこともできる）。読めない・範囲外の入力では保存できない。
struct NumberInputView: View {
    let title: String
    let unit: String
    let hint: String
    let initial: Double?
    let parse: (String) -> Double?
    var display: ((Double) -> String)?
    let save: (Double?) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saveFailed = false
    @FocusState private var focused: Bool

    private var parsed: Double? { parse(text) }

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField(title, text: $text)
                        .keyboardType(unit == "分" ? .numberPad : .decimalPad)
                        .focused($focused)
                    Text(unit).foregroundStyle(Theme.subtext)
                }
            } footer: {
                if !text.isEmpty, parsed == nil {
                    Text("入力できる範囲: \(hint)").foregroundStyle(Theme.restOver)
                } else if let value = parsed, let display {
                    Text(display(value))
                } else {
                    Text(hint)
                }
            }
            if initial != nil {
                Section {
                    Button("未設定に戻す", role: .destructive) {
                        if save(nil) { dismiss() } else { saveFailed = true }
                    }
                }
            }
        }
        .themedListBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    guard let value = parsed else { return }
                    if save(value) { dismiss() } else { saveFailed = true }
                }
                .disabled(parsed == nil)
            }
        }
        .onAppear {
            if text.isEmpty, let initial {
                text = unit == "分" ? String(Int(initial)) : NumberText.trimmed(initial, fractionDigits: 1)
            }
            focused = true
        }
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("入力はそのままです。もう一度お試しください。")
        }
    }
}
