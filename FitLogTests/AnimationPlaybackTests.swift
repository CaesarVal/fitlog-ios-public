import XCTest
import AVFoundation
@testable import FitLog

/// S10 アニメーションページの再生の出し入れ（静止画のページとの往復）をテストする。
/// 実機での表示・再生の確認は別（ここではプレイヤーへの指示と、同梱素材での実プレイヤーの状態だけを確かめる）。
@MainActor
final class AnimationPlaybackTests: XCTestCase {

    /// 再生・停止の呼び出しを記録する偽のプレイヤー。
    private final class FakePlayer: LoopPlaying {
        var plays = 0
        var pauses = 0
        var playing = false
        func play() { plays += 1; playing = true }
        func pause() { pauses += 1; playing = false }
    }

    func testRoundTripResumesSamePlayer() {
        var made: [FakePlayer] = []
        let playback = AnimationPlayback(make: {
            let player = FakePlayer()
            made.append(player)
            return player
        })

        playback.appear()
        XCTAssertEqual(made.count, 1)
        XCTAssertTrue(made[0].playing)

        // 静止画のページへ移る → 止める（プレイヤーは残す）
        playback.disappear()
        XCTAssertFalse(made[0].playing)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertTrue(playback.player === made[0])

        // アニメーションのページへ戻る → 同じプレイヤーで再生を再開する（以前はここで止まったままだった）
        playback.appear()
        XCTAssertTrue(made[0].playing)
        XCTAssertTrue(playback.isPlaying)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(playback.createdCount, 1)

        // 何度往復しても1つのまま、見えないときは止まっている
        for _ in 0..<3 {
            playback.disappear()
            XCTAssertFalse(made[0].playing)
            playback.appear()
            XCTAssertTrue(made[0].playing)
        }
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(made[0].plays, 5)
        XCTAssertEqual(made[0].pauses, 4)
    }

    func testDisappearBeforeAppearDoesNothing() {
        var made = 0
        let playback = AnimationPlayback(make: { made += 1; return FakePlayer() })
        playback.disappear()
        XCTAssertNil(playback.player)
        XCTAssertEqual(made, 0)
        XCTAssertFalse(playback.isPlaying)
    }

    func testMissingAssetShowsPlaceholderWithoutPlayer() {
        let playback = AnimationPlayback(catalogId: "E999")
        playback.appear()
        XCTAssertNil(playback.player)
        XCTAssertEqual(playback.createdCount, 0)
        XCTAssertFalse(playback.isPlaying)
        playback.disappear()
        playback.appear()
        XCTAssertNil(playback.player)
    }

    /// 同梱の素材（E001）で実際の AVQueuePlayer を作り、往復しても同じプレイヤーで再生が再開されること。
    func testRealBundledVideoResumesAfterRoundTrip() throws {
        let playback = AnimationPlayback(catalogId: "E001")
        playback.appear()
        let video = try XCTUnwrap(playback.player as? LoopingVideo)
        XCTAssertEqual(video.player.rate, 1)

        playback.disappear()
        XCTAssertEqual(video.player.rate, 0)
        XCTAssertEqual(video.player.timeControlStatus, .paused)

        playback.appear()
        XCTAssertTrue(playback.player === video)
        XCTAssertEqual(video.player.rate, 1)
        XCTAssertNotEqual(video.player.timeControlStatus, .paused)
        XCTAssertEqual(playback.createdCount, 1)
        playback.disappear()
    }
}
