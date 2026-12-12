import Foundation
import SwiftData

/// S24 ダッシュボード設定の規則（SPEC.md §3 S24【確】）。ホームのカード3種の表示オン/オフと並び順。
enum DashboardRule {
    /// 種類を一意にする規則（S21 と同じ考え方）。並び順（同じなら ID）で並べ、種類ごとに最初の行を使う。
    /// 重なった行は消さずに duplicates として返す。
    static func canonical(_ rows: [DashboardCardSetting]) -> (kept: [DashboardCardSetting], duplicates: [DashboardCardSetting]) {
        let sorted = rows.sorted { $0.order != $1.order ? $0.order < $1.order : $0.id.uuidString < $1.id.uuidString }
        var seen = Set<DashboardCardType>()
        var kept: [DashboardCardSetting] = []
        var duplicates: [DashboardCardSetting] = []
        for row in sorted {
            if seen.insert(row.cardType).inserted { kept.append(row) } else { duplicates.append(row) }
        }
        return (kept, duplicates)
    }

    /// ホームに出すカード（表示するものを並び順で）。設定のない種類は初期値（表示）で末尾に並べる。
    static func visibleCards(_ rows: [DashboardCardSetting]) -> [DashboardCardType] {
        let kept = canonical(rows).kept
        let present = Set(kept.map(\.cardType))
        return kept.filter(\.isVisible).map(\.cardType) + DashboardCardType.allCases.filter { !present.contains($0) }
    }
}

/// 設定を保存できなかった（読み込み時に初期値を作って保存するとき）。
struct SettingsSaveError: Error {}

/// S22 設定・S23 通知設定・S24 ダッシュボード設定（SPEC.md §3 S22〜S24【確】）。
/// 通知は休憩タイマーだけ（お知らせ・ルーティン配信は作らない）。
extension WorkoutStore {

    // MARK: - S23 通知設定

    /// 通知設定（なければ休憩タイマー通知オンで作って保存する）。
    func notificationSetting() throws -> NotificationSetting {
        if let existing = try context.fetch(FetchDescriptor<NotificationSetting>()).first { return existing }
        let created = NotificationSetting(restTimerEnabled: true)
        context.insert(created)
        guard save() else {
            context.delete(created)
            throw SettingsSaveError()
        }
        return created
    }

    /// 休憩タイマー通知のオン/オフを保存する。失敗したら元に戻して false。
    func setRestTimerNotificationAndSave(_ enabled: Bool) -> Bool {
        guard let setting = try? notificationSetting() else { return false }
        let old = setting.restTimerEnabled
        return performReverting({ setting.restTimerEnabled = enabled }, revert: { setting.restTimerEnabled = old })
    }

    // MARK: - S24 ダッシュボード設定

    /// 3種のカードの設定を並び順で返す。足りない種類は表示で末尾に足して保存する（重なった行は消さない）。
    func dashboardCards() throws -> [DashboardCardSetting] {
        let rows = try context.fetch(FetchDescriptor<DashboardCardSetting>())
        let kept = DashboardRule.canonical(rows).kept
        let present = Set(kept.map(\.cardType))
        let missing = DashboardCardType.allCases.filter { !present.contains($0) }
        guard !missing.isEmpty else { return kept }
        var next = (rows.map(\.order).max() ?? -1) + 1
        var added: [DashboardCardSetting] = []
        for type in missing {
            let card = DashboardCardSetting(cardType: type, isVisible: true, order: next)
            context.insert(card)
            added.append(card)
            next += 1
        }
        guard save() else {
            added.forEach(context.delete)
            throw SettingsSaveError()
        }
        return kept + added
    }

    /// ホームに出すカード（表示するものを並び順で）。
    func visibleDashboardCards() throws -> [DashboardCardType] {
        DashboardRule.visibleCards(try context.fetch(FetchDescriptor<DashboardCardSetting>()))
    }

    /// カードの表示オン/オフを保存する。
    func setCardVisibleAndSave(_ card: DashboardCardSetting, visible: Bool) -> Bool {
        let old = card.isVisible
        return performReverting({ card.isVisible = visible }, revert: { card.isVisible = old })
    }

    /// 並べ替えて保存する（List の onMove と同じ指定）。並び順は0から振り直し、重なった行は後ろへ回す。失敗したら元の順に戻す。
    func moveCardsAndSave(_ cards: [DashboardCardSetting], from source: IndexSet, to destination: Int) -> Bool {
        let reordered = RestSettingsRule.moved(cards, from: source, to: destination)
        guard let rows = try? context.fetch(FetchDescriptor<DashboardCardSetting>()) else { return false }
        let keptIds = Set(reordered.map(\.id))
        let others = rows.filter { !keptIds.contains($0.id) }
            .sorted { $0.order != $1.order ? $0.order < $1.order : $0.id.uuidString < $1.id.uuidString }
        let old = rows.map { ($0, $0.order) }
        return performReverting({
            for (index, card) in reordered.enumerated() { card.order = index }
            for (index, row) in others.enumerated() { row.order = reordered.count + index }
        }, revert: {
            for (row, order) in old { row.order = order }
        })
    }
}
