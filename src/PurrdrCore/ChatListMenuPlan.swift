import Foundation

/// 聊天列表長按選單的項目(與舊列表的 SwiftUI contextMenu 相同)。
public enum ChatListMenuItem: Sendable, Equatable, Hashable {
    case details
    /// 在檔案 tab 顯示這個檔案所在的資料夾(#1142)。
    case revealInFiles
    case copyPath
    case copyContent
    case share
    case copyOutput
    case copyCommand
    case cancelSending
    /// 訊息選單(#1523):複製與分享都用訊息的純文字。
    case copyMessage
    case shareMessage
    /// 選取長按位置的那個字(#1524);按在程式碼、表格等非文字區塊時選取整個區塊的文字。
    case selectMessage
}

/// 哪一種列、帶哪些事實,決定選單有哪些項目。
public enum ChatListMenuKind: Sendable, Equatable {
    case none
    case file(hasCopyableContent: Bool, hasShareableFile: Bool, canRevealInFiles: Bool = false)
    case image
    case shell(hasCopyableOutput: Bool)
    /// 離線佇列裡的訊息:還能取消(沒送出的問題訊息有自己的按鈕)才有選單。
    case queuedPrompt(canCancel: Bool)
    /// Agent 回覆(#1523)。`hasText`:純文字不是空的(只有圖片的訊息沒有複製與分享)。
    case message(hasText: Bool, canSelectText: Bool = true)
}

/// 依列種類排出選單項目;空陣列表示這一列沒有選單(留給文字選取)。
public enum ChatListMenuPlan {
    /// Agent 回覆的項目:由純文字判斷有沒有東西可複製(只有圖片的訊息沒有)。
    /// `canSelectText`:這個畫面能不能依長按位置程式選取(對話列表可以;SwiftUI contextMenu 不行,就沒有「選擇」)。
    public static func messageItems(plainText: String, canSelectText: Bool = true) -> [ChatListMenuItem] {
        items(for: .message(hasText: !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, canSelectText: canSelectText))
    }

    public static func items(for kind: ChatListMenuKind) -> [ChatListMenuItem] {
        switch kind {
        case .none:
            return []
        case .file(let hasCopyableContent, let hasShareableFile, let canRevealInFiles):
            var items: [ChatListMenuItem] = [.details]
            if canRevealInFiles { items.append(.revealInFiles) }
            items.append(.copyPath)
            if hasCopyableContent { items.append(.copyContent) }
            if hasShareableFile { items.append(.share) }
            return items
        case .image:
            return [.copyPath]
        case .shell(let hasCopyableOutput):
            return hasCopyableOutput ? [.copyOutput, .copyCommand] : [.copyCommand]
        case .queuedPrompt(let canCancel):
            return canCancel ? [.cancelSending] : []
        case .message(let hasText, let canSelectText):
            guard hasText else { return [] }
            return canSelectText ? [.copyMessage, .selectMessage, .shareMessage] : [.copyMessage, .shareMessage]
        }
    }
}

/// 追蹤選單開著與否:只在狀態改變時回報,UIKit 重複的回呼忽略。
public struct ChatListMenuTracker: Sendable {
    public private(set) var isOpen = false

    public init() {}

    /// 狀態有改變時回傳新狀態,沒改變回傳 `nil`。
    public mutating func menuDidChange(isOpen newValue: Bool) -> Bool? {
        guard newValue != isOpen else { return nil }
        isOpen = newValue
        return newValue
    }
}
