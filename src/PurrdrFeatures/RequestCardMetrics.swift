import SwiftUI

/// 核准卡與提問卡共用的尺寸(設計稿畫板 29)。
enum RequestCardMetrics {
    static let cornerRadius: CGFloat = 24
    /// 選項列右側附屬位置的邊長(轉圈、鍵盤圖示共用,列高不隨送出狀態改變)。
    static let accessorySize: CGFloat = 22
    /// 按下的選項的淡底不透明度(主色疊在卡片底上,主要色字對它 ≥ 4.5:1)。
    static let pressedFillOpacity = 0.22
    /// 每個選項是獨立的圓角底(圓角 14、列高 48、列距 6)。
    static let optionCornerRadius: CGFloat = 14
    static let optionSpacing: CGFloat = 6
    static let optionHeight: CGFloat = 48
}
