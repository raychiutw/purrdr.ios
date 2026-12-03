import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport

/// 聊天 model 測試共用的「聊天通道」來源(ADR-0024):取代舊的逐行讀法的假對話紀錄。
/// 假連線負責 herdr 的操作,對話紀錄經 `ScriptedChannel` 的聊天通道回主機解析好的訊息。
enum ConversationChannelSource {
    typealias Page = HostServiceProtocol.ConversationPage
    typealias Channel = TranscriptFeedChannelTests.ScriptedChannel

    static let paneID = "w1:p6"
    nonisolated static let sessionID = TranscriptFeedChannelTests.sessionID
    nonisolated static let path = TranscriptFeedChannelTests.path

    /// 開啟時的快照:一問一答。
    static func openPage() -> Page {
        Page(
            reset: true,
            messages: [
                TranscriptFeedChannelTests.json("m1", "user", "hello"),
                TranscriptFeedChannelTests.json("m2", "assistant", "hi there"),
            ], cursor: "c1")
    }

    /// Agent 工作中寫出的新訊息(使用者打的字)。
    static func addedPage() -> Page {
        Page(reset: false, messages: [TranscriptFeedChannelTests.json("m3", "user", "more")], cursor: "c2")
    }

    static func channel(_ connection: FakeHostConnection, openPage: Page = openPage()) -> Channel {
        Channel(base: connection, openPage: openPage, locatedFile: TranscriptFile(path: path, size: 1))
    }

    static func reader(_ channel: Channel) -> TranscriptReader {
        TranscriptReader(connection: channel)
    }
}
