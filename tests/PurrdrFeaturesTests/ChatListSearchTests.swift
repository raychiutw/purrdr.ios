import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 聊天列表搜尋(#1706):最後一句也找得到,多個詞各自比對、可分散在不同欄位。
@Suite("聊天列表搜尋:最後一句與多個詞")
struct ChatListSearchTests {
    private static let host = HostSelection.host(UUID())

    private static func tabs(_ query: String, last: String = "番茄的種子已經整理好了", fromYou: Bool = false) -> [String] {
        let agent = Agent(
            paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .idle, workspaceLabel: "ledger",
            session: AgentSessionReference(kind: "id", value: "s-1"), tabID: "w1:t1")
        let snapshot = HostSnapshot(
            version: "", workspaces: [Workspace(id: "w1", number: 1, label: "ledger")], agents: [agent],
            tabs: [Tab(id: "w1:t1", workspaceID: "w1", number: 1, label: "api")], panes: [])
        let source = AgentListProjection.Source(
            host: host, name: "Studio", snapshot: snapshot,
            previews: ["w1:p1": MessagePreview(text: last, date: nil, isFromUser: fromYou)])
        return AgentListProjection.spacesSections(sources: [source], query: query).flatMap(\.tabs).map(\.key)
    }

    @Test("搜尋最後一句裡的字找得到,使用者自己送的也一樣", arguments: [false, true])
    func lastMessage(fromYou: Bool) {
        #expect(Self.tabs("種子", fromYou: fromYou) == ["w1:t1"])
    }

    @Test("多個詞分散在名稱、Workspace、主機與最後一句,全部符合才列出")
    func termsAcrossFields() {
        #expect(Self.tabs("  api   studio ledger 番茄 ") == ["w1:t1"])
    }

    @Test("有一個詞哪裡都找不到就不列", arguments: ["番茄 南瓜", "studio 南瓜"])
    func everyTermMustMatch(_ query: String) {
        #expect(Self.tabs(query) == [])
    }

    @Test("不分大小寫與變音符號")
    func insensitive() {
        #expect(Self.tabs("CAFE LEDGER", last: "Meet at the Café") == ["w1:t1"])
    }
}

@Suite("聊天列表搜尋:名稱的標示")
struct ChatListSearchHighlightTests {
    private static func title(_ name: String, query: String) -> [ChatSearch.Segment] {
        let tab = SpacesTab(
            host: .demo, key: "w1:t1", title: name, target: .pane(ChatRoute(host: .demo, paneID: "w1:p1")), tabName: name)
        return ChatRowContent(tab: tab, query: query).titleSegments
    }

    @Test("每個詞在名稱裡的每一處都標示,大小寫照原文")
    func everyOccurrence() {
        #expect(Self.title("Api 番茄 api", query: "API 番") == [
            .init("Api", isMatch: true), .init(" "), .init("番", isMatch: true), .init("茄 "), .init("api", isMatch: true),
        ])
    }

    @Test("重疊的詞併成一段;變音符號不同也標得到")
    func overlapping() {
        #expect(Self.title("Café menu", query: "cafe afe") == [.init("Café", isMatch: true), .init(" menu")])
    }

    @Test("沒在搜尋或名稱裡沒有時不標示", arguments: ["", "  ", "南瓜"])
    func noMatch(_ query: String) {
        #expect(Self.title("api", query: query) == [.init("api")])
    }
}
