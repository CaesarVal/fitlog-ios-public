import AVFoundation

/// アプリの音を、ほかのアプリの音楽に重ねる設定（2026-12-16 本人要望）。
/// 種目のモーション動画（無音）を再生しても、聴いている音楽を止めない。
/// 休憩のビープ音と同じ .ambient + .mixWithOthers（消音スイッチに従い、ほかのアプリの音を止めない）。
enum MixingAudio {
    static let category: AVAudioSession.Category = .ambient
    static let options: AVAudioSession.CategoryOptions = [.mixWithOthers]

    /// 音楽に重ねる設定にする。起動時と、動画を再生する直前に呼ぶ。
    /// 設定に失敗しても動画の再生は止めない（音楽が止まるかどうかだけの違い）。
    static func configure(_ session: AudioCategorySetting = AVAudioSession.sharedInstance()) {
        try? session.setCategory(category, options: options)
    }
}

/// 音の設定を切り替えられるもの（テストで差し替える）。AVAudioSession はそのまま当てはまる。
protocol AudioCategorySetting: AnyObject {
    func setCategory(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) throws
}

extension AVAudioSession: AudioCategorySetting {}
