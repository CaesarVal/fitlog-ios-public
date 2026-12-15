import AVFoundation
import Observation

/// 再生・一時停止できるもの（テストで差し替える）。
protocol LoopPlaying: AnyObject {
    func play()
    func pause()
}

/// ループ動画（AVQueuePlayer と、ループを保つ AVPlayerLooper をまとめて持つ）。
/// 無音で再生し、ほかのアプリの音楽は止めない（MixingAudio）。
final class LoopingVideo: LoopPlaying {
    let player: AVQueuePlayer
    private let looper: AVPlayerLooper

    init(url: URL) {
        let queue = AVQueuePlayer()
        queue.isMuted = true
        // 動画の音でほかの音を止めない・外部画面へ送らない
        queue.audiovisualBackgroundPlaybackPolicy = .pauses
        queue.allowsExternalPlayback = false
        queue.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
        player = queue
    }

    func play() {
        MixingAudio.configure()
        player.play()
    }
    func pause() { player.pause() }
}

/// S10 アニメーションページの再生の出し入れ（SPEC.md §3 S10、§7）。
/// - 見えたら再生する。プレイヤーは最初に見えたときに1つだけ作り、そのあとは同じものの再生を再開する（二重に作らない）
/// - 見えなくなったら（静止画のページへ移った・画面を閉じた）一時停止する
/// - 素材がなければプレイヤーを作らない（案内を出す）
@MainActor
@Observable
final class AnimationPlayback {
    private(set) var player: (any LoopPlaying)?
    /// プレイヤーを作った回数（二重生成の確認用）。
    private(set) var createdCount = 0
    /// いま再生しているか。
    private(set) var isPlaying = false
    @ObservationIgnored private let make: () -> (any LoopPlaying)?

    init(make: @escaping () -> (any LoopPlaying)?) {
        self.make = make
    }

    /// カタログIDの動画で再生する（素材がなければ作らない）。
    convenience init(catalogId: String, bundle: Bundle = .main) {
        self.init(make: { AnimationAssets.videoURL(for: catalogId, in: bundle).map(LoopingVideo.init(url:)) })
    }

    /// ページが見えたとき。既存のプレイヤーがあればその再生を再開する。
    func appear() {
        if player == nil {
            guard let created = make() else { return }
            player = created
            createdCount += 1
        }
        player?.play()
        isPlaying = true
    }

    /// ページが見えなくなったとき。プレイヤーは残したまま止める。
    func disappear() {
        player?.pause()
        isPlaying = false
    }
}
