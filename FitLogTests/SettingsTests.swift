import XCTest
import SwiftData
@testable import FitLog

/// S22 設定・S23 通知設定・S24 ダッシュボード設定をテストする（SPEC.md §3 S22〜S24）。
final class SettingsTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: WorkoutStore!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: DashboardCardSetting.self, NotificationSetting.self, BodyPartRestSetting.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        store = WorkoutStore(context: context)
    }

    override func tearDownWithError() throws {
        store = nil
        context = nil
        container = nil
    }

    /// 保存が必ず失敗するストア。
    private func failing() -> WorkoutStore {
        var failing = store!
        failing.saveHandler = { throw CocoaError(.fileWriteUnknown) }
        return failing
    }

    // MARK: - S22 導線

    func testSettingsRoutesExist() {
        // マイページのギア → 設定、設定 → ダッシュボード設定。休息期間設定はホームと設定の2か所から同じ行き先。
        XCTAssertNotEqual(AppRoute.settings, AppRoute.dashboardSettings)
        XCTAssertFalse(AppRoute.settings.isPicker)
        XCTAssertFalse(AppRoute.dashboardSettings.isRoutinePicker)
    }

    // MARK: - S23 通知設定

    func testRestTimerNotificationDefaultsOnAndSaves() throws {
        XCTAssertTrue(store.restTimerNotificationEnabled())
        XCTAssertTrue(try store.notificationSetting().restTimerEnabled)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<NotificationSetting>()), 1)

        XCTAssertTrue(store.setRestTimerNotificationAndSave(false))
        XCTAssertFalse(store.restTimerNotificationEnabled())
        XCTAssertTrue(store.setRestTimerNotificationAndSave(true))
        XCTAssertTrue(store.restTimerNotificationEnabled())
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<NotificationSetting>()), 1)
    }

    func testRestTimerNotificationSaveFailureReverts() throws {
        _ = try store.notificationSetting()
        XCTAssertFalse(failing().setRestTimerNotificationAndSave(false))
        XCTAssertTrue(store.restTimerNotificationEnabled())
    }

    // MARK: - S24 ダッシュボード設定

    func testDashboardDefaultsAllVisibleInOrder() throws {
        XCTAssertEqual(try store.visibleDashboardCards(), [.weightGraph, .weeklyTime, .restRings])
        let cards = try store.dashboardCards()
        XCTAssertEqual(cards.map(\.cardType), [.weightGraph, .weeklyTime, .restRings])
        XCTAssertTrue(cards.allSatisfy(\.isVisible))
        // 2回目は作り直さない
        _ = try store.dashboardCards()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DashboardCardSetting>()), 3)
    }

    func testHideAndReorderReflectOnHome() throws {
        let cards = try store.dashboardCards()
        XCTAssertTrue(store.setCardVisibleAndSave(cards[0], visible: false))
        XCTAssertEqual(try store.visibleDashboardCards(), [.weeklyTime, .restRings])

        // 部位ごとの休息期間を先頭へ
        XCTAssertTrue(store.moveCardsAndSave(cards, from: IndexSet(integer: 2), to: 0))
        XCTAssertEqual(try store.dashboardCards().map(\.cardType), [.restRings, .weightGraph, .weeklyTime])
        XCTAssertEqual(try store.visibleDashboardCards(), [.restRings, .weeklyTime])

        // 全部オフならホームのカードはなし
        for card in try store.dashboardCards() { XCTAssertTrue(store.setCardVisibleAndSave(card, visible: false)) }
        XCTAssertEqual(try store.visibleDashboardCards(), [])
    }

    func testDashboardSaveFailureReverts() throws {
        let cards = try store.dashboardCards()
        XCTAssertFalse(failing().setCardVisibleAndSave(cards[1], visible: false))
        XCTAssertTrue(cards[1].isVisible)
        XCTAssertFalse(failing().moveCardsAndSave(cards, from: IndexSet(integer: 0), to: 3))
        XCTAssertEqual(try store.dashboardCards().map(\.cardType), [.weightGraph, .weeklyTime, .restRings])
    }

    func testDashboardDuplicatesAndMissingTypes() throws {
        // 同じ種類が重なっていても1枚だけ出す（元の行は消さない）。設定のない種類は表示で末尾に。
        let a = DashboardCardSetting(cardType: .restRings, isVisible: true, order: 0)
        let b = DashboardCardSetting(cardType: .restRings, isVisible: false, order: 1)
        let c = DashboardCardSetting(cardType: .weightGraph, isVisible: false, order: 2)
        [a, b, c].forEach(context.insert)
        try context.save()

        XCTAssertEqual(try store.visibleDashboardCards(), [.restRings, .weeklyTime])
        let cards = try store.dashboardCards()
        XCTAssertEqual(cards.map(\.cardType), [.restRings, .weightGraph, .weeklyTime])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DashboardCardSetting>()), 4)

        // 並べ替えても重なった行は後ろへ回り、表示は変わらない
        XCTAssertTrue(store.moveCardsAndSave(cards, from: IndexSet(integer: 0), to: 3))
        XCTAssertEqual(try store.dashboardCards().map(\.cardType), [.weightGraph, .weeklyTime, .restRings])
        XCTAssertGreaterThan(b.order, a.order)
        XCTAssertEqual(try store.visibleDashboardCards(), [.weeklyTime, .restRings])
    }

    // MARK: - レビュー対応: 読み込み前・失敗時の扱い

    func testHomeShowsNoCardsUntilSettingsLoad() throws {
        // 読み込む前・読み込みに失敗したときは、どのカードも出さない（非表示の体重などを見せない）
        XCTAssertEqual(HomeCardsState.loading.cards, [])
        XCTAssertEqual(DashboardRule.homeState(.failure(CocoaError(.fileReadUnknown))), .failed)
        XCTAssertEqual(HomeCardsState.failed.cards, [])

        // 読み込めたら設定どおり（体重を非表示にしていれば出さない）
        let cards = try store.dashboardCards()
        XCTAssertTrue(store.setCardVisibleAndSave(cards[0], visible: false))
        let state = DashboardRule.homeState(Result { try store.visibleDashboardCards() })
        XCTAssertEqual(state, .loaded([.weeklyTime, .restRings]))
        XCTAssertFalse(state.cards.contains(.weightGraph))

        // 再試行で読めれば表示に戻る（失敗から回復）
        var current = DashboardRule.homeState(.failure(CocoaError(.fileReadUnknown)))
        XCTAssertEqual(current.cards, [])
        current = DashboardRule.homeState(Result { try store.visibleDashboardCards() })
        XCTAssertEqual(current.cards, [.weeklyTime, .restRings])
    }

    func testRestNotificationNotScheduledWhenSettingUnreadable() throws {
        // 読み込みに失敗したら予約しない
        XCTAssertFalse(RestNotificationRule.enabled(.failure(CocoaError(.fileReadUnknown))))
        // 正常に読めて設定がない初期状態だけ既定のオン
        XCTAssertTrue(RestNotificationRule.enabled(.success(nil)))
        XCTAssertTrue(store.restTimerNotificationEnabled())
        // 設定があればその値
        XCTAssertFalse(RestNotificationRule.enabled(.success(false)))
        XCTAssertTrue(RestNotificationRule.enabled(.success(true)))
        XCTAssertTrue(store.setRestTimerNotificationAndSave(false))
        XCTAssertFalse(store.restTimerNotificationEnabled())
    }
}
