import SwiftUI
import SwiftData

/// S21 休息期間設定（SPEC.md §3 S21【確】）。ホームの「部位ごとの休息期間」のギアから開く
/// （設定 S22 からの入り口は、設定画面の工程で足す）。
/// 全10部位を表示順に並べ、右側のチップで休息日数（1〜30日）か「非表示」を選ぶ。「並び替え」でドラッグして順番を変える。
/// ホームの休息リングは、この表示順で表示する部位だけを出す（リングの数え方は確定仕様のまま）。
struct RestSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var settings: [BodyPartRestSetting] = []
    @State private var loadFailed = false
    @State private var saveFailed = false
    @State private var editMode: EditMode = .inactive

    private var store: WorkoutStore { WorkoutStore(context: modelContext) }

    var body: some View {
        Group {
            if loadFailed {
                LoadFailedView(retry: reload)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        ForEach(settings) { setting in
                            row(setting)
                        }
                        .onMove(perform: move)
                    } footer: {
                        Text("ホームの休息リングには、表示にした部位がこの順番で出ます。日数は、その部位のセットを最後に完了した日を0日目として数えます。")
                    }
                }
                .environment(\.editMode, $editMode)
            }
        }
        .background(Theme.background)
        .navigationTitle("休息期間設定")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "完了" : "並び替え") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                }
            }
        }
        .onAppear(perform: reload)
        .alert("保存できませんでした", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("もう一度お試しください。")
        }
    }

    private func row(_ setting: BodyPartRestSetting) -> some View {
        HStack(spacing: 10) {
            Circle().fill(setting.bodyPart.color).frame(width: 10, height: 10)
            Text(setting.bodyPart.displayName).foregroundStyle(Theme.text)
            Spacer()
            Menu {
                Button("非表示") {
                    if !store.setRestVisibleAndSave(setting, visible: false) { saveFailed = true }
                }
                Divider()
                ForEach(RestSettingsRule.dayOptions, id: \.self) { days in
                    Button("\(days)日") { choose(days, for: setting) }
                }
            } label: {
                Text(RestSettingsRule.chip(restDays: setting.restDays, isVisible: setting.isVisible))
                    .font(.subheadline.bold())
                    .foregroundStyle(setting.isVisible ? .white : Theme.subtext)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(setting.isVisible ? Theme.primary : Theme.card, in: Capsule())
                    .overlay(Capsule().stroke(Theme.subtext.opacity(setting.isVisible ? 0 : 0.4)))
            }
            .disabled(editMode.isEditing)
            .accessibilityLabel("\(setting.bodyPart.displayName)の休息期間")
            .accessibilityValue(RestSettingsRule.chip(restDays: setting.restDays, isVisible: setting.isVisible))
        }
    }

    /// 日数を選ぶと、その日数で表示にする（非表示だった部位も表示に戻る）。
    private func choose(_ days: Int, for setting: BodyPartRestSetting) {
        let okDays = store.setRestDaysAndSave(setting, days: days)
        let okVisible = setting.isVisible || store.setRestVisibleAndSave(setting, visible: true)
        if !(okDays && okVisible) { saveFailed = true }
    }

    private func move(from source: IndexSet, to destination: Int) {
        if store.moveRestSettingsAndSave(settings, from: source, to: destination) {
            settings = RestSettingsRule.moved(settings, from: source, to: destination)
        } else {
            saveFailed = true
        }
    }

    private func reload() {
        do {
            settings = try store.restSettings()
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }
}
