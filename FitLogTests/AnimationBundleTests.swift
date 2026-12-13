import XCTest
@testable import FitLog

/// 段階9: 自作104種目のアニメーション素材（動画・静止画・サムネイル）がアプリに同梱され、
/// カタログIDから AnimationAssets で参照できることを確かめる（SPEC.md §7、§7.1）。
final class AnimationBundleTests: XCTestCase {

    /// アプリ本体（テストはアプリ上で動くので Bundle.main がアプリ）。
    private let app = Bundle.main

    private func catalogIds() throws -> [String] {
        let ids = CatalogSeed.loadFromCSV().map(\.catalogId)
        XCTAssertEqual(ids.count, 104)
        return ids
    }

    /// 同梱された素材の一覧（Animations 配下とバンドル直下のどちらに置かれても数える）。
    private func bundledAnimationFiles() -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"^E[0-9]{3}(_thumb)?\.(mp4|jpg)$"#)
        var names: [String] = []
        for ext in ["mp4", "jpg"] {
            let urls = (app.urls(forResourcesWithExtension: ext, subdirectory: AnimationAssets.subdirectory) ?? [])
                + (app.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? [])
            for url in urls {
                let name = url.lastPathComponent
                if pattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil { names.append(name) }
            }
        }
        return names.sorted()
    }

    func testEveryCatalogExerciseHasAllThreeAssets() throws {
        for id in try catalogIds() {
            let video = AnimationAssets.videoURL(for: id, in: app)
            let still = AnimationAssets.stillImageURL(for: id, in: app)
            let thumb = AnimationAssets.thumbnailURL(for: id, in: app)
            XCTAssertEqual(video?.lastPathComponent, "\(id).mp4", id)
            XCTAssertEqual(still?.lastPathComponent, "\(id).jpg", id)
            // サムネイルは静止画への代替ではなく、専用の _thumb.jpg が見つかること
            XCTAssertEqual(thumb?.lastPathComponent, "\(id)_thumb.jpg", id)
        }
    }

    func testBundleHasExactly312AnimationFilesMatchingCatalog() throws {
        let ids = try catalogIds()
        let expected = ids.flatMap { ["\($0).mp4", "\($0).jpg", "\($0)_thumb.jpg"] }.sorted()
        let bundled = bundledAnimationFiles()
        XCTAssertEqual(bundled.count, 312)
        XCTAssertEqual(bundled, expected)
    }

    func testAssetFilesAreRealVideoAndJPEG() throws {
        for id in try catalogIds() {
            guard let video = AnimationAssets.videoURL(for: id, in: app),
                  let still = AnimationAssets.stillImageURL(for: id, in: app),
                  let thumb = AnimationAssets.thumbnailURL(for: id, in: app) else {
                XCTFail("素材がない: \(id)"); continue
            }
            let mp4 = try Data(contentsOf: video)
            XCTAssertGreaterThan(mp4.count, 1_000, id)
            XCTAssertEqual(String(data: mp4.subdata(in: 4..<8), encoding: .ascii), "ftyp", id)
            for url in [still, thumb] {
                let jpg = try Data(contentsOf: url)
                XCTAssertGreaterThan(jpg.count, 1_000, url.lastPathComponent)
                XCTAssertEqual(Array(jpg.prefix(2)), [0xFF, 0xD8], url.lastPathComponent)
            }
        }
    }
}
