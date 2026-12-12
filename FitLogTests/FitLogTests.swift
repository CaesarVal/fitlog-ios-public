import XCTest
@testable import FitLog

/// SPEC.md §6 の検証式をテストする。
final class FitLogTests: XCTestCase {

    /// 推定1RM（O'Conner式）。検証: 9kg×10回 → 11.25kg。
    func testEstimated1RM() {
        XCTAssertEqual(Calculations.estimated1RM(weightKg: 9, reps: 10), 11.25, accuracy: 0.001)
        XCTAssertEqual(Calculations.estimated1RM(weightKg: 8, reps: 10), 10.0, accuracy: 0.001)
        XCTAssertEqual(Calculations.estimated1RM(weightKg: 5.5, reps: 10), 6.875, accuracy: 0.001)
        // 35kg×15回 → 48.125kg（S10 最大RMの検証値）。
        XCTAssertEqual(Calculations.estimated1RM(weightKg: 35, reps: 15), 48.125, accuracy: 0.001)
    }

    /// 種目ボリューム = Σ（重量 × 回数、完了セットのみ）。
    func testExerciseVolume() {
        let sets = [
            (weightKg: 26.0, reps: 10, isCompleted: true),
            (weightKg: 26.0, reps: 10, isCompleted: true),
            (weightKg: 26.0, reps: 10, isCompleted: false),
        ]
        XCTAssertEqual(Calculations.exerciseVolume(sets: sets), 520)
    }

    /// 1セットの最大ボリューム重量。検証: 35kg×15回 → 525kg。
    func testMaxSetVolume() {
        let sets = [(weightKg: 26.0, reps: 10), (weightKg: 35.0, reps: 15)]
        XCTAssertEqual(Calculations.maxSetVolume(sets: sets), 525)
    }

    /// 週の開始日は日曜日。
    func testStartOfWeekIsSunday() {
        // 2026-12-03 は木曜日。週の開始は 2026-11-29（日曜）。
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 3
        let thursday = Calendar(identifier: .gregorian).date(from: components)!
        let start = Calculations.startOfWeek(for: thursday)
        XCTAssertEqual(Calendar(identifier: .gregorian).component(.weekday, from: start), 1)
        XCTAssertEqual(Calendar(identifier: .gregorian).component(.day, from: start), 29)
    }

    // MARK: - RoutineTargetSet（SPEC.md §5、v2.2）

    /// 目標セットの往復保存: 新項目（秒数・kcal）を含む全項目が保持される。
    func testRoutineTargetSetRoundTrip() {
        let sets = [
            RoutineTargetSet(weightKg: 26, reps: 10),
            RoutineTargetSet(durationSec: 600, kcal: 85),
            RoutineTargetSet(durationSec: 60),
            RoutineTargetSet(reps: 15),
        ]
        let exercise = RoutineExercise(routineId: UUID(), exerciseId: UUID(), order: 0, sets: sets)
        XCTAssertEqual(exercise.sets, sets)
    }

    /// nil の項目は JSON のキーごと省略される。
    func testRoutineTargetSetEncodesWithoutNilKeys() {
        let json = RoutineExercise.encodeSets([RoutineTargetSet(weightKg: 26, reps: 10)])
        XCTAssertFalse(json.contains("durationSec"))
        XCTAssertFalse(json.contains("kcal"))
    }

    /// 旧JSON（weightKg/reps のみ）の読み込み互換。欠けた項目は nil。
    func testRoutineTargetSetLegacyJSON() {
        let exercise = RoutineExercise(routineId: UUID(), exerciseId: UUID(), order: 0)
        exercise.setsJSON = "[{\"weightKg\": 26, \"reps\": 10}]"
        XCTAssertEqual(exercise.sets, [RoutineTargetSet(weightKg: 26, reps: 10)])
        // 旧形式で項目が欠けていても読める。
        exercise.setsJSON = "[{\"weightKg\": 20}]"
        XCTAssertEqual(exercise.sets, [RoutineTargetSet(weightKg: 20)])
    }

    // MARK: - AnimationAssets（SPEC.md §7、v2.2）

    /// カタログIDからアセット名を解決できる（数件）。
    func testAnimationAssetFileNames() {
        XCTAssertEqual(AnimationAssets.videoFileName(for: "E001"), "E001.mp4")
        XCTAssertEqual(AnimationAssets.stillImageFileName(for: "E001"), "E001.jpg")
        XCTAssertEqual(AnimationAssets.thumbnailFileName(for: "E001"), "E001_thumb.jpg")
        XCTAssertEqual(AnimationAssets.videoFileName(for: "E064"), "E064.mp4")
        XCTAssertEqual(AnimationAssets.thumbnailFileName(for: "E104"), "E104_thumb.jpg")
    }

    /// Bundleにファイルが無くても名前解決だけはでき、URL解決は nil を返す。
    func testAnimationAssetURLsWithoutFiles() {
        let bundle = Bundle(for: FitLogTests.self)
        XCTAssertNil(AnimationAssets.videoURL(for: "E001", in: bundle))
        XCTAssertNil(AnimationAssets.stillImageURL(for: "E001", in: bundle))
        XCTAssertNil(AnimationAssets.thumbnailURL(for: "E001", in: bundle))
    }

    /// CatalogSeed がカタログIDからアセット名を入れる。
    func testCatalogSeedSetsAssetNames() {
        let exercises = CatalogSeed.loadFromCSV()
        XCTAssertEqual(exercises.count, 104)
        let first = exercises.first { $0.catalogId == "E001" }
        XCTAssertEqual(first?.thumbnailAsset, "E001_thumb.jpg")
        XCTAssertEqual(first?.animationAsset, "E001.mp4")
    }
}
