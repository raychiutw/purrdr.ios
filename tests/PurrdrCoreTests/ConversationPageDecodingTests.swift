import Foundation
import PurrdrCore
import Testing

/// 聊天通道頁面(ADR-0024、#824):訊息解碼、依 id 合併、metadata／進度取自主機。
@Suite("聊天通道頁面解碼", .timeLimit(.minutes(1)))
struct ConversationPageDecodingTests {
    typealias Page = HostServiceProtocol.ConversationPage

    static func json(_ id: String, _ role: String, _ text: String) -> String {
        #"{"id":"\#(id)","role":"\#(role)","parts":[{"type":"text","text":"\#(text)"}]}"#
    }

    static func message(_ id: String, _ text: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: nil, parts: [.text(text)])
    }

    @Test("訊息:依序解出，看不懂的那一則略過")
    func messagesDecodeInOrderAndSkipUnreadable() {
        let page = Page(reset: true, messages: [Self.json("a", "user", "hi"), "not json", Self.json("b", "assistant", "yo")])

        let messages = ConversationPageDecoding.messages(in: page)

        #expect(messages.map(\.id) == ["a", "b"])
    }

    @Test("合併:同 id 取代、新 id 接在後面，並回報有沒有取代")
    func mergeReplacesByIDAndAppendsNew() {
        let known = [Self.message("a", "old"), Self.message("b", "keep")]

        let merge = ConversationPageDecoding.merge([Self.message("a", "new"), Self.message("c", "added")], into: known)

        #expect(merge.merged.map(\.id) == ["a", "b", "c"])
        #expect(merge.merged.first?.parts == [.text("new")])
        #expect(merge.added.map(\.id) == ["c"])
        #expect(merge.replacedExisting)
    }

    @Test("合併:全是新 id 時沒有取代")
    func mergeWithOnlyNewMessagesReplacesNothing() {
        let merge = ConversationPageDecoding.merge([Self.message("z", "x")], into: [Self.message("a", "y")])

        #expect(!merge.replacedExisting)
        #expect(merge.added.map(\.id) == ["z"])
    }

    @Test("metadata:快照整份換上，沒帶的欄位清掉")
    func resetReplacesMetadataWholesale() {
        let previous = TranscriptMetadata(model: "old-model", contextTokens: 5, effort: "low", permissionMode: "plan", approvalPolicy: "never")
        let page = Page(
            reset: true, messages: [], metadata: .init(model: "claude-opus-4-7", effort: "high"),
            progress: .init(context: .init(tokens: 1234), permissionMode: "acceptEdits"))

        let metadata = ConversationPageDecoding.metadata(applying: page, to: previous)

        #expect(metadata == TranscriptMetadata(model: "claude-opus-4-7", contextTokens: 1234, effort: "high", permissionMode: "acceptEdits"))
    }

    @Test("metadata:增量沒帶就沿用;帶了就整份換上")
    func incrementKeepsWhatItDoesNotCarry() {
        let previous = TranscriptMetadata(model: "m", contextTokens: 5, effort: "low", permissionMode: "plan", approvalPolicy: "never")

        let untouched = ConversationPageDecoding.metadata(applying: Page(reset: false, messages: []), to: previous)
        #expect(untouched == previous)

        let onlyProgress = ConversationPageDecoding.metadata(
            applying: Page(reset: false, messages: [], progress: .init(permissionMode: "bypassPermissions")), to: previous)
        #expect(onlyProgress.model == "m")
        #expect(onlyProgress.permissionMode == "bypassPermissions")
        #expect(onlyProgress.contextTokens == nil)
    }

    @Test("進度:context 與待辦取自主機，百分比用主機給的上限")
    func progressComesFromHost() {
        let page = Page(
            reset: true, messages: [],
            progress: .init(context: .init(tokens: 50_000, limit: 200_000), todos: [
                .init(text: "寫測試", status: "completed"), .init(text: "實作", status: "in_progress"), .init(text: "收尾", status: "pending")
            ]))

        let progress = ConversationPageDecoding.progress(applying: page, to: AgentProgress())

        #expect(progress.contextPercent == 25)
        #expect(progress.contextLimit == 200_000)
        #expect(progress.todos.map(\.status) == [.completed, .inProgress, .pending])
        #expect(progress.todoDone == 1)
    }

    @Test("進度:主機沒給上限就不猜百分比;增量沒帶就沿用")
    func progressWithoutLimitDoesNotGuess() {
        let withoutLimit = ConversationPageDecoding.progress(
            applying: Page(reset: true, messages: [], progress: .init(context: .init(tokens: 900))), to: AgentProgress())
        #expect(withoutLimit.contextPercent == nil)

        let previous = AgentProgress(contextPercent: 40, todos: [.init(text: "a", status: .pending)])
        #expect(ConversationPageDecoding.progress(applying: Page(reset: false, messages: []), to: previous) == previous)
        #expect(ConversationPageDecoding.progress(applying: Page(reset: true, messages: []), to: previous).isEmpty)
    }

    @Test("權限模式:曾出現的模式依序，再加上目前的")
    func observedPermissionModesIncludeCurrent() {
        let page = Page(
            reset: true, messages: [], progress: .init(permissionMode: "plan", observedPermissionModes: ["normal", "bypassPermissions"]))

        #expect(ConversationPageDecoding.observedPermissionModes(in: page) == ["normal", "bypassPermissions", "plan"])
        #expect(ConversationPageDecoding.observedPermissionModes(in: Page(reset: false, messages: [])).isEmpty)
    }
}
