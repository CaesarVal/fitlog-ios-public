import Foundation
import SwiftData

/// S21 休息期間設定（SPEC.md §3 S21【確】）。部位ごとの目標休息日数・表示/非表示・表示順を持つ。
/// ホームの休息リング（S01）はこの設定の表示順で、表示する部位だけを出す。リングの数え方（確定仕様）は変えない。
enum RestSettingsRule {
    /// 選べる休息日数（日）。
    static let dayOptions = Array(1...30)

    /// 並べ替えた結果（List の onMove と同じ指定。範囲外の位置は無視する）。
    static func moved<T>(_ items: [T], from source: IndexSet, to destination: Int) -> [T] {
        let indices = source.filter { items.indices.contains($0) }.sorted()
        guard !indices.isEmpty, (0...items.count).contains(destination) else { return items }
        var result = items
        let moving = indices.map { items[$0] }
        for index in indices.reversed() { result.remove(at: index) }
        let insertAt = destination - indices.filter { $0 < destination }.count
        result.insert(contentsOf: moving, at: insertAt)
        return result
    }

    /// 部位を一意にする規則（設定画面とホームの休息リングで共通）。表示順（同じなら ID）で並べ、部位ごとに最初の行を使う。
    /// 重なった行は消さずに duplicates として返す（元データは残す）。
    static func canonical(_ rows: [BodyPartRestSetting]) -> (kept: [BodyPartRestSetting], duplicates: [BodyPartRestSetting]) {
        let sorted = rows.sorted { $0.order != $1.order ? $0.order < $1.order : $0.id.uuidString < $1.id.uuidString }
        var seen = Set<BodyPart>()
        var kept: [BodyPartRestSetting] = []
        var duplicates: [BodyPartRestSetting] = []
        for row in sorted {
            if seen.insert(row.bodyPart).inserted { kept.append(row) } else { duplicates.append(row) }
        }
        return (kept, duplicates)
    }

    /// 右側のチップ（例: 1日／非表示）。
    static func chip(restDays: Int, isVisible: Bool) -> String {
        isVisible ? "\(restDays)日" : "非表示"
    }
}

extension WorkoutStore {

    /// 全10部位の設定を表示順で返す。足りない部位があれば初期値（筋トレ7部位は表示・休息1日、ほかは非表示）で末尾に足して保存する。
    /// 同じ部位が重なっていれば、表示順の先のものを使う。
    func restSettings() throws -> [BodyPartRestSetting] {
        let rows = try context.fetch(FetchDescriptor<BodyPartRestSetting>())
        let saved = RestSettingsRule.canonical(rows).kept
        let present = Set(saved.map(\.bodyPart))
        let missing = BodyPart.allCases.filter { !present.contains($0) }
        guard !missing.isEmpty else { return saved }
        var next = (rows.map(\.order).max() ?? -1) + 1
        var added: [BodyPartRestSetting] = []
        for part in missing {
            let visible = Self.defaultRestSettings.first { $0.part == part }?.isVisible ?? false
            let setting = BodyPartRestSetting(bodyPart: part, restDays: 1, isVisible: visible, order: next)
            context.insert(setting)
            added.append(setting)
            next += 1
        }
        guard save() else {
            added.forEach(context.delete)
            throw ProfileSaveError()
        }
        return saved + added
    }

    /// 休息日数を変えて保存する（1〜30日）。範囲外は保存しない。失敗したら元に戻して false。
    func setRestDaysAndSave(_ setting: BodyPartRestSetting, days: Int) -> Bool {
        guard RestSettingsRule.dayOptions.contains(days) else { return false }
        let old = setting.restDays
        return performReverting({ setting.restDays = days }, revert: { setting.restDays = old })
    }

    /// 日数を選んで表示にする（非表示だった部位も表示に戻す）。日数と表示を1つの操作としてまとめて保存し、
    /// 失敗したら両方を元に戻す（片方だけが反映されることはない）。範囲外の日数は保存しない。
    func setRestDaysShownAndSave(_ setting: BodyPartRestSetting, days: Int) -> Bool {
        guard RestSettingsRule.dayOptions.contains(days) else { return false }
        let oldDays = setting.restDays, oldVisible = setting.isVisible
        return performReverting({
            setting.restDays = days
            setting.isVisible = true
        }, revert: {
            setting.restDays = oldDays
            setting.isVisible = oldVisible
        })
    }

    /// 表示・非表示を変えて保存する。
    func setRestVisibleAndSave(_ setting: BodyPartRestSetting, visible: Bool) -> Bool {
        let old = setting.isVisible
        return performReverting({ setting.isVisible = visible }, revert: { setting.isVisible = old })
    }

    /// 並べ替えて保存する（List の onMove と同じ指定）。表示順は 0 から振り直す。失敗したら元の順に戻す。
    /// 同じ部位の重なった行（消さずに残している）は、振り直した後ろへ回し、部位を一意にする規則で選ばれる行が変わらないようにする。
    func moveRestSettingsAndSave(_ settings: [BodyPartRestSetting], from source: IndexSet, to destination: Int) -> Bool {
        let reordered = RestSettingsRule.moved(settings, from: source, to: destination)
        guard let rows = try? context.fetch(FetchDescriptor<BodyPartRestSetting>()) else { return false }
        let keptIds = Set(reordered.map(\.id))
        // 並べ替えの対象でない行（重なった行）は、今の並びのまま後ろへ
        let duplicates = rows.filter { !keptIds.contains($0.id) }
            .sorted { $0.order != $1.order ? $0.order < $1.order : $0.id.uuidString < $1.id.uuidString }
        let old = rows.map { ($0, $0.order) }
        return performReverting({
            for (index, setting) in reordered.enumerated() { setting.order = index }
            for (index, row) in duplicates.enumerated() { row.order = reordered.count + index }
        }, revert: {
            for (row, order) in old { row.order = order }
        })
    }
}
