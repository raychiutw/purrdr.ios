#if os(iOS)
import Foundation
import PurrdrCore
import UIKit

/// 長按選單的一個項目:`perform` 做事;分享改由列表用系統分享面板呈現(帶 `shareURL`)。
struct ChatListMenuEntry {
    let item: ChatListMenuItem
    var shareURL: URL?
    /// 分享一段純文字(訊息選單,#1523)。
    var shareText: String?
    /// 「選擇」(#1524):由列表依長按的位置選取文字。
    var selectsText = false
    var perform: @MainActor () -> Void = {}
}

extension ChatListMenuItem {
    /// 一個項目在選單上的樣子(標題字串與 SwiftUI 版 contextMenu 共用 catalog 的 key)。
    struct Presentation {
        let title: String
        let symbolName: String
        var isDestructive = false
    }

    /// 所有項目的標題、圖示與破壞性,一張對照表。
    var presentation: Presentation {
        switch self {
        case .details: Presentation(title: String(localized: "Details"), symbolName: "info.circle")
        case .revealInFiles: Presentation(title: String(localized: "Show in Files"), symbolName: "folder")
        case .copyPath: Presentation(title: String(localized: "Copy Path"), symbolName: Self.copySymbolName)
        case .copyContent: Presentation(title: String(localized: "Copy Content"), symbolName: Self.copySymbolName)
        case .share: Presentation(title: String(localized: "Share"), symbolName: "square.and.arrow.up")
        case .copyOutput: Presentation(title: String(localized: "Copy Output"), symbolName: Self.copySymbolName)
        case .copyCommand: Presentation(title: String(localized: "Copy Command"), symbolName: Self.copySymbolName)
        case .reply: Presentation(title: String(localized: "Reply"), symbolName: "arrowshape.turn.up.left")
        case .copyMessage: Presentation(title: String(localized: "Copy Message"), symbolName: Self.copySymbolName)
        case .shareMessage: Presentation(title: String(localized: "Share"), symbolName: "square.and.arrow.up")
        case .selectMessage: Presentation(title: String(localized: "Select Message"), symbolName: "character.cursor.ibeam")
        case .cancelSending: Presentation(title: String(localized: "Cancel Sending"), symbolName: "xmark", isDestructive: true)
        }
    }

    private static let copySymbolName = "document.on.document"
}
#endif
