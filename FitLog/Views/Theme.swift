import SwiftUI

/// シックな配色（SPEC.md §4）。参考アプリのライムグリーンは使わない。
enum Theme {
    static let background = Color(hex: 0xF5F3EF)  // ウォームオフホワイト
    static let card = Color.white
    static let primary = Color(hex: 0x2F3E3A)    // 深いチャコールグリーン
    static let accent = Color(hex: 0x7A8B7E)     // 落ち着いたセージ
    static let text = Color(hex: 0x26292B)       // 濃いチャコール
    static let subtext = Color(hex: 0x8A8F93)    // グレー

    // 休息リングの状態色（SPEC.md §3 S21。彩度を落とした色味）
    static let restIdle = Color(hex: 0xB9BDC0)     // グレー（記録なし・今日）
    static let restResting = Color(hex: 0x4F7CAC)  // 青（あと○日）
    static let restReached = Color(hex: 0x5E8F6A)  // 緑（目標達成）
    static let restOver = Color(hex: 0xD08A4E)     // オレンジ（超過○日）
}

extension RestState {
    /// リングと文字の色。
    var color: Color {
        switch self {
        case .noRecord, .today: return Theme.restIdle
        case .resting: return Theme.restResting
        case .reached: return Theme.restReached
        case .over: return Theme.restOver
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// 部位カラー（SPEC.md §4。機能色として残し、彩度を落とした色味に統一）。
extension BodyPart {
    var color: Color {
        switch self {
        case .chest: return Color(hex: 0xC25B56)       // 赤
        case .back: return Color(hex: 0x5E8F6A)        // 緑
        case .shoulder: return Color(hex: 0xD08A4E)    // 橙
        case .biceps: return Color(hex: 0xC9A227)      // 黄
        case .triceps: return Color(hex: 0x8FAE5A)     // 黄緑
        case .legs: return Color(hex: 0x4E8A8A)        // 青緑
        case .abs: return Color(hex: 0x8A7BA8)         // 紫
        case .cardio: return Color(hex: 0x6FA8B8)      // 水色
        case .weightlifting: return Color(hex: 0x8A8F93)
        case .other: return Color(hex: 0x8A8F93)
        }
    }
}
