import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 畫面、小工具與即時動態**唯一**能挑的顏色角色(前景與控制項填色)。打錯名稱編不過;色值、外觀與系統色都不在呼叫端。
/// **底色不在這裡**:畫面只說「這是什麼」(`card`、`box`、`field`、`listRow`、`surfaceMark`……),由容器決定。
/// 每個 case 對一筆同名的 `Token`(`TokenTable`)。
public enum PaletteColor: CaseIterable, Sendable {
    /// 列與列之間的分隔線(系統分隔線是半透明的;表格值是不透明版,列按下時的底色用它)。
    case separator
    /// 主要文字。
    case ink
    /// 次要文字(副標、時間、狀態);停用按鈕的字。
    case inkSecondary
    /// 所有綠底填色:淺色是 App 綠,深色是同色系較深的綠。
    case accent
    /// 綠底上的字與符號。
    case onAccent
    /// 綠色文字。
    case accentText
    /// 使用者泡泡上的字。
    case onBubbleUser
    /// Agent 泡泡上的字。
    case onBubbleAgent
    /// 工作中狀態點與文字。
    case statusWorking
    /// 需要你:狀態點與文字。
    case statusNeedsYou
    /// 完成、閒置狀態點。
    case statusIdle
    /// 破壞性動作與錯誤文字。
    case destructive
    /// 用量環「充足」(70% 以下)。
    case usageAmple
    /// 用量環「偏高」(70% 起)。
    case usageLow
    /// 用量環「將用完」(85% 起)。
    case usageDepleted
    /// 未讀標記與左滑紅色動作的底(白字)。
    case badge
    /// 引用左側直線。
    case quoteBar
    /// 頭像底色(白字)。
    case avatar1
    /// 頭像底色(白字)。
    case avatar2
    /// 頭像底色(白字)。
    case avatar3
    /// 頭像底色(白字)。
    case avatar4
    /// 頭像底色(白字)。
    case avatar5
    /// 頭像底色(白字);中性。
    case avatar6
    /// 底部分頁列的選取色。
    case tabSelected
    /// 流量圖 Wi-Fi 與送出(Agent 頭像藍的色相,#1613)。
    case dataUsageWifi
    /// 流量圖行動網路、總計與收到(#1613)。
    case dataUsageCellular
    /// 流量圖「其他」(中性灰)。
    case dataUsageOther
    /// 用量條與用量環的軌道(半透明)。
    case usageTrack
    /// 淡綠底(膠囊、卡片選取)。
    case accentWash
    /// 圖示的淡綠圓底。
    case accentWashStrong
    /// 搜尋命中的高亮。
    case searchHighlight
    /// 列上「剛剛」標籤的底。
    case needsYouWash
    /// 按下時疊上的淡色。
    case pressedWash
    /// 用量面板圓環的軌道。
    case usageTrackInk
    /// 圖片檢視器的黑底,不隨外觀變。
    case mediaBackdrop
    /// 黑底上的白色字與控制項。
    case onMedia
    /// 黑底上的次要字(頁數)。
    case onMediaSecondary
    /// 黑底上的圖片說明。
    case onMediaCaption
    /// 黑底上沒選到的分頁圓點。
    case onMediaDim
    /// 照片上記號的深底。
    case photoMark
    /// PDF 頁面縮圖的紙,固定白。
    case paper
    /// 白字底(徽章、頭像)上的字。
    case onFill
    /// 小工具頭像狀態點的外圈。
    case avatarDotRing
    /// 左滑中性動作的底。
    case swipeNeutral
    /// 終端機停用按鍵的字。
    case terminalKeyInkDimmed
    /// 程式碼上色:關鍵字。
    case syntaxKeyword
    /// 程式碼上色:字串。
    case syntaxString
    /// 程式碼上色:註解。
    case syntaxComment
    /// 程式碼上色:數字。
    case syntaxNumber
    /// 程式碼上色:型別。
    case syntaxType
    /// 程式碼上色:函式。
    case syntaxFunction
    /// 程式碼上色:屬性。
    case syntaxAttribute
    /// 程式碼上色:meta。
    case syntaxMeta
    /// 程式碼上色:常值。
    case syntaxLiteral
    /// 程式碼上色:變數。
    case syntaxVariable
    /// 程式碼上色:內建。
    case syntaxBuiltIn

    var token: Token {
        switch self {
        case .separator: .separator
        case .ink: .ink
        case .inkSecondary: .inkSecondary
        case .accent: .accent
        case .onAccent: .onAccent
        case .accentText: .accentText
        case .onBubbleUser: .onBubbleUser
        case .onBubbleAgent: .onBubbleAgent
        case .statusWorking: .statusWorking
        case .statusNeedsYou: .statusNeedsYou
        case .statusIdle: .statusIdle
        case .destructive: .destructive
        case .usageAmple: .usageAmple
        case .usageLow: .usageLow
        case .usageDepleted: .usageDepleted
        case .badge: .badge
        case .quoteBar: .quoteBar
        case .avatar1: .avatar1
        case .avatar2: .avatar2
        case .avatar3: .avatar3
        case .avatar4: .avatar4
        case .avatar5: .avatar5
        case .avatar6: .avatar6
        case .tabSelected: .tabSelected
        case .dataUsageWifi: .dataUsageWifi
        case .dataUsageCellular: .dataUsageCellular
        case .dataUsageOther: .dataUsageOther
        case .usageTrack: .usageTrack
        case .accentWash: .accentWash
        case .accentWashStrong: .accentWashStrong
        case .searchHighlight: .searchHighlight
        case .needsYouWash: .needsYouWash
        case .pressedWash: .pressedWash
        case .usageTrackInk: .usageTrackInk
        case .mediaBackdrop: .mediaBackdrop
        case .onMedia: .onMedia
        case .onMediaSecondary: .onMediaSecondary
        case .onMediaCaption: .onMediaCaption
        case .onMediaDim: .onMediaDim
        case .photoMark: .photoMark
        case .paper: .paper
        case .onFill: .onFill
        case .avatarDotRing: .avatarDotRing
        case .swipeNeutral: .swipeNeutral
        case .terminalKeyInkDimmed: .terminalKeyInkDimmed
        case .syntaxKeyword: .syntaxKeyword
        case .syntaxString: .syntaxString
        case .syntaxComment: .syntaxComment
        case .syntaxNumber: .syntaxNumber
        case .syntaxType: .syntaxType
        case .syntaxFunction: .syntaxFunction
        case .syntaxAttribute: .syntaxAttribute
        case .syntaxMeta: .syntaxMeta
        case .syntaxLiteral: .syntaxLiteral
        case .syntaxVariable: .syntaxVariable
        case .syntaxBuiltIn: .syntaxBuiltIn
        }
    }

    public var color: Color { token.color }

    #if canImport(UIKit)
    public var uiColor: UIColor { token.uiColor }
    #endif
}

extension ShapeStyle where Self == Color {
    /// `.foregroundStyle(.palette(.ink))`。
    public static func palette(_ role: PaletteColor) -> Color { role.color }
}
