import Foundation
import HealthKit

/// カラダ記録の HealthKit 連携（SPEC.md §3 S03）。
/// アプリ内では体重等を入力せず、ヘルスケアに入力された値を読み取るだけ。
/// - 体重 → bodyMass
/// - 体脂肪率 → bodyFatPercentage
/// - 筋肉量 → 除脂肪体重（leanBodyMass）で代替（ヘルスケアに「筋肉量」の型はない）
struct BodySample {
    let date: Date
    let weightKg: Double?
    let bodyFatPercent: Double?   // % 単位（例: 18.5）
    let leanBodyMassKg: Double?
}

@MainActor
final class HealthKitService: ObservableObject {
    private let store = HKHealthStore()
    /// 実行中の変更監視。画面へ戻るたびに増えないよう、1回だけ始める。
    private var observerQueries: [HKObserverQuery] = []
    /// 監視から呼ぶ処理（最後に渡されたもの）。
    private var onChange: (() -> Void)?

    static let readTypes: Set<HKObjectType> = {
        var types: Set<HKObjectType> = []
        if let t = HKObjectType.quantityType(forIdentifier: .bodyMass) { types.insert(t) }
        if let t = HKObjectType.quantityType(forIdentifier: .bodyFatPercentage) { types.insert(t) }
        if let t = HKObjectType.quantityType(forIdentifier: .leanBodyMass) { types.insert(t) }
        return types
    }()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// 初回の読み取り許可を求める。拒否された場合は連携オフとして扱う。
    func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            return true
        } catch {
            return false
        }
    }

    /// 指定日の最新サンプルを1件ずつ取得する（その日の代表値）。
    func fetchLatestSample(for date: Date) async -> BodySample? {
        guard isAvailable else { return nil }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        async let weight = latestQuantity(.bodyMass, unit: .gramUnit(with: .kilo), start: start, end: end)
        async let fat = latestQuantity(.bodyFatPercentage, unit: .percent(), start: start, end: end)
        async let lean = latestQuantity(.leanBodyMass, unit: .gramUnit(with: .kilo), start: start, end: end)
        let values = await (weight, fat, lean)
        // 3項目とも無ければ「データなし」とする。
        guard values.0 != nil || values.1 != nil || values.2 != nil else { return nil }
        return BodySample(date: date, weightKg: values.0, bodyFatPercent: values.1, leanBodyMassKg: values.2)
    }

    /// 過去 N 日分の体重サンプル（日次代表値 = その日の最新値）を日付順で返す。
    func fetchRecentWeightSamples(days: Int) async -> [(date: Date, weightKg: Double)] {
        guard isAvailable,
              let type = HKQuantityType.quantityType(forIdentifier: .bodyMass) else { return [] }
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: Date()).addingTimeInterval(86400)
        guard let start = calendar.date(byAdding: .day, value: -days, to: end) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                var byDay: [Date: Double] = [:]
                for sample in (samples as? [HKQuantitySample] ?? []) {
                    let day = calendar.startOfDay(for: sample.startDate)
                    // 同じ日の複数サンプルは最新値で上書きする（サンプルは日付昇順）。
                    byDay[day] = sample.quantity.doubleValue(for: .gramUnit(with: .kilo))
                }
                let result = byDay.sorted { $0.key < $1.key }.map { (date: $0.key, weightKg: $0.value) }
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    /// 指定日の全サンプル（体重・体脂肪率・除脂肪体重）を時刻順で返す（S03）。体脂肪率は % 単位に直す。
    /// 取得に失敗したら投げる（「データなし」と区別するため）。ヘルスケアを使えない端末では空。
    func fetchReadings(on day: Date) async throws -> [BodyReading] {
        guard isAvailable else { return [] }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        async let weight = samples(.bodyMass, unit: .gramUnit(with: .kilo), scale: 1, metric: .weight, start: start, end: end)
        async let fat = samples(.bodyFatPercentage, unit: .percent(), scale: 100, metric: .bodyFat, start: start, end: end)
        async let lean = samples(.leanBodyMass, unit: .gramUnit(with: .kilo), scale: 1, metric: .leanBodyMass, start: start, end: end)
        let all = try await weight + fat + lean
        return all.sorted { $0.date < $1.date }
    }

    /// ヘルスケアの変更を検知する（アプリ表示時＋バックグラウンド更新）。
    /// 2回目以降の呼び出しでは監視を増やさず、呼ぶ処理だけを差し替える。
    func startObserving(onChange: @escaping () -> Void) {
        self.onChange = onChange
        guard isAvailable, observerQueries.isEmpty else { return }
        for type in Self.readTypes {
            guard let sampleType = type as? HKSampleType else { continue }
            let query = HKObserverQuery(sampleType: sampleType, predicate: nil) { [weak self] _, completionHandler, _ in
                Task { @MainActor in self?.onChange?() }
                completionHandler()
            }
            store.execute(query)
            observerQueries.append(query)
        }
    }

    /// 監視を止める（サービスを手放すとき）。
    func stopObserving() {
        for query in observerQueries { store.stop(query) }
        observerQueries.removeAll()
        onChange = nil
    }

    /// 実行中の監視の数（テスト・確認用）。
    var observerCount: Int { observerQueries.count }

    // MARK: - Private

    private func samples(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        scale: Double,
        metric: BodyMetric,
        start: Date,
        end: Date
    ) async throws -> [BodyReading] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                // 「データがない」は空として扱い、それ以外の失敗は呼び出し元へ返す。
                if let error, (error as? HKError)?.code != .errorNoData {
                    continuation.resume(throwing: error)
                    return
                }
                let readings = (samples as? [HKQuantitySample] ?? []).map {
                    BodyReading(id: $0.uuid, date: $0.startDate, metric: metric, value: $0.quantity.doubleValue(for: unit) * scale)
                }
                continuation.resume(returning: readings)
            }
            store.execute(query)
        }
    }

    private func latestQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate, limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                let value = (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit)
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }
}
