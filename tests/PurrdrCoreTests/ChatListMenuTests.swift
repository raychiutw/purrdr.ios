import Foundation
import PurrdrCore
import Testing

/// 聊天列表長按選單的項目規則與開關追蹤(#488):項目與舊列表(SwiftUI contextMenu)相同。
@Suite("聊天列表:長按選單")
struct ChatListMenuTests {
    @Test("檔案卡片:詳細、複製路徑;有內容才有複製內容;下載好了才有分享")
    func fileCardItems() {
        #expect(ChatListMenuPlan.items(for: .file(hasCopyableContent: false, hasShareableFile: false)) == [.details, .copyPath])
        #expect(ChatListMenuPlan.items(for: .file(hasCopyableContent: true, hasShareableFile: false)) == [.details, .copyPath, .copyContent])
        #expect(
            ChatListMenuPlan.items(for: .file(hasCopyableContent: true, hasShareableFile: true))
                == [.details, .copyPath, .copyContent, .share])
        #expect(ChatListMenuPlan.items(for: .file(hasCopyableContent: false, hasShareableFile: true)) == [.details, .copyPath, .share])
    }

    @Test("檔案卡片:能在檔案中顯示時,「在檔案中顯示」排在詳細之後(#1142)")
    func fileCardRevealInFiles() {
        #expect(
            ChatListMenuPlan.items(for: .file(hasCopyableContent: false, hasShareableFile: false, canRevealInFiles: true))
                == [.details, .revealInFiles, .copyPath])
        #expect(
            ChatListMenuPlan.items(for: .file(hasCopyableContent: true, hasShareableFile: true, canRevealInFiles: true))
                == [.details, .revealInFiles, .copyPath, .copyContent, .share])
    }

    @Test("圖片卡片只有複製路徑")
    func imageCardItems() {
        #expect(ChatListMenuPlan.items(for: .image) == [.copyPath])
    }

    @Test("shell 區塊:有輸出才有複製輸出,永遠有複製指令")
    func shellItems() {
        #expect(ChatListMenuPlan.items(for: .shell(hasCopyableOutput: true)) == [.copyOutput, .copyCommand])
        #expect(ChatListMenuPlan.items(for: .shell(hasCopyableOutput: false)) == [.copyCommand])
    }

    @Test("Agent 回覆:能送出時第一項是回覆,其後複製、分享,順序固定(#1523、#1525)")
    func messageItems() {
        #expect(ChatListMenuPlan.messageItems(plainText: "hello", canReply: true) == [.reply, .copyMessage, .selectMessage, .shareMessage])
        #expect(ChatListMenuPlan.messageItems(plainText: "hello", canReply: true, canSelectText: false) == [.reply, .copyMessage, .shareMessage])
    }

    @Test("唯讀或不能送出:沒有回覆,複製、選擇、分享照舊(#1525、#1524)")
    func noReplyWhenCannotSend() {
        #expect(ChatListMenuPlan.messageItems(plainText: "hello", canReply: false) == [.copyMessage, .selectMessage, .shareMessage])
        #expect(ChatListMenuPlan.messageItems(plainText: "hello", canReply: false, canSelectText: false) == [.copyMessage, .shareMessage])
        #expect(ChatListMenuPlan.messageItems(plainText: "", canReply: true, canSelectText: false).isEmpty)
    }

    @Test("只有圖片的訊息:純文字是空的,沒有複製也沒有分享")
    func imageOnlyMessageHasNoMenu() {
        #expect(ChatListMenuPlan.messageItems(plainText: "", canReply: true).isEmpty)
        #expect(ChatListMenuPlan.messageItems(plainText: " \n\t", canReply: true).isEmpty)
        #expect(ChatListMenuPlan.messageItems(plainText: MessagePlainText.make(markdown: "![shot](https://example.com/a.png)"), canReply: true).isEmpty)
    }

    @Test("非訊息的卡片(檔案、圖片、shell、佇列)沒有訊息選單項目")
    func cardsHaveNoMessageItems() {
        let kinds: [ChatListMenuKind] = [
            .none, .file(hasCopyableContent: true, hasShareableFile: true, canRevealInFiles: true), .image,
            .shell(hasCopyableOutput: true), .queuedPrompt(canCancel: true),
        ]
        for kind in kinds {
            let items = ChatListMenuPlan.items(for: kind)
            #expect(!items.contains(.reply) && !items.contains(.copyMessage) && !items.contains(.shareMessage))
        }
    }

    @Test("離線佇列的訊息:能取消才有取消送出")
    func queuedPromptItems() {
        #expect(ChatListMenuPlan.items(for: .queuedPrompt(canCancel: true)) == [.cancelSending])
        #expect(ChatListMenuPlan.items(for: .queuedPrompt(canCancel: false)).isEmpty)
    }

    @Test("沒有選單的列(文字訊息等)回空,留給文字選取")
    func plainRowHasNoItems() {
        #expect(ChatListMenuPlan.items(for: .none).isEmpty)
    }

    @Test("選單開關:只在狀態改變時回報,重複的回呼忽略")
    func trackerReportsChangesOnly() {
        var tracker = ChatListMenuTracker()
        #expect(!tracker.isOpen)
        #expect(tracker.menuDidChange(isOpen: false) == nil)
        #expect(tracker.menuDidChange(isOpen: true) == true)
        #expect(tracker.isOpen)
        #expect(tracker.menuDidChange(isOpen: true) == nil)
        #expect(tracker.menuDidChange(isOpen: false) == false)
        #expect(!tracker.isOpen)
    }
}
