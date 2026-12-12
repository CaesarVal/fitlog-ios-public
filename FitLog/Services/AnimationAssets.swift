import Foundation

/// アニメーション素材の命名規則（SPEC.md §7）。
/// 素材はカタログID（E001 等）から直接参照する。パスは種目マスタ等に別途保存しない。
/// 命名規則はこの enum に一集約する。
/// - 動画: Resources/Animations/<カタログID>.mp4（ループ動画）
/// - 静止画: Resources/Animations/<カタログID>.jpg（2ページ目）
/// - サムネイル: Resources/Animations/<カタログID>_thumb.jpg
enum AnimationAssets {

    /// 素材を置く Bundle 内のサブディレクトリ名。
    static let subdirectory = "Animations"

    /// ループ動画のファイル名（例: E001 → "E001.mp4"）。
    static func videoFileName(for catalogId: String) -> String {
        "\(catalogId).mp4"
    }

    /// 静止画のファイル名（例: E001 → "E001.jpg"）。
    static func stillImageFileName(for catalogId: String) -> String {
        "\(catalogId).jpg"
    }

    /// サムネイルのファイル名（例: E001 → "E001_thumb.jpg"）。
    static func thumbnailFileName(for catalogId: String) -> String {
        "\(catalogId)_thumb.jpg"
    }

    /// ループ動画の Bundle 内 URL。ファイルが無ければ nil。
    static func videoURL(for catalogId: String, in bundle: Bundle = .main) -> URL? {
        url(forResource: catalogId, withExtension: "mp4", in: bundle)
    }

    /// 静止画の Bundle 内 URL。ファイルが無ければ nil。
    static func stillImageURL(for catalogId: String, in bundle: Bundle = .main) -> URL? {
        url(forResource: catalogId, withExtension: "jpg", in: bundle)
    }

    /// サムネイルの Bundle 内 URL。`_thumb.jpg` が無ければ静止画を流用する。
    /// どちらも無ければ nil。
    static func thumbnailURL(for catalogId: String, in bundle: Bundle = .main) -> URL? {
        if let thumb = url(forResource: "\(catalogId)_thumb", withExtension: "jpg", in: bundle) {
            return thumb
        }
        return stillImageURL(for: catalogId, in: bundle)
    }

    /// Bundle 内のリソースを探す。Animations サブディレクトリ配下を先に探し、
    /// 無ければ Bundle 直下も探す（フォルダ参照かグループかの違いを吸収する）。
    private static func url(forResource name: String, withExtension ext: String, in bundle: Bundle) -> URL? {
        if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory) {
            return url
        }
        return bundle.url(forResource: name, withExtension: ext)
    }
}
