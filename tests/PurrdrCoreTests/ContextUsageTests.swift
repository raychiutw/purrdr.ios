import Foundation
import PurrdrCore
import Testing

/// context 的顯示(ADR-0023):有上限才算百分比;查不到上限只給 token 數,不猜。
@Suite("context 用量的顯示")
struct ContextUsageTests {
    @Test("有上限:百分比四捨五入,最多 100")
    func percentWithLimit() {
        #expect(ContextUsage(tokens: 140_010, limit: 200_000).percent == 70)
        #expect(ContextUsage(tokens: 1_200_000, limit: 1_000_000).percent == 100)
    }

    @Test("沒有上限(或上限是 0):沒有百分比,只剩 token 數")
    func tokensOnlyWithoutLimit() {
        #expect(ContextUsage(tokens: 90_000, limit: nil).percent == nil)
        #expect(ContextUsage(tokens: 90_000, limit: 0).percent == nil)
        #expect(ContextUsage(tokens: 90_000, limit: nil).tokens == 90_000)
        #expect(ContextUsage(tokens: 90_000, limit: nil).hasLimit == false)
    }

    @Test("主機服務推送的 context 直接換過來,上限沒有就是沒有")
    func fromHostContext() {
        let withLimit = ContextUsage(HostServiceProtocol.TranscriptContext(tokens: 50_000, limit: 200_000))
        let withoutLimit = ContextUsage(HostServiceProtocol.TranscriptContext(tokens: 50_000))
        #expect(withLimit.percent == 25)
        #expect(withoutLimit.percent == nil)
        #expect(withoutLimit.tokens == 50_000)
    }

    @Test("status line 回報的上限優先於對話紀錄,百分比以它的為準")
    func statusLineWins() throws {
        let progress = AgentProgress.latest(in: [Self.assistant(cacheRead: 100_000)], dialect: .claude)
        let status = ClaudeSessionStatus(sessionID: "s", contextPercent: 40, contextWindowSize: 1_000_000)

        let usage = try #require(ContextUsage(progress: progress, status: status))

        #expect(usage.limit == 1_000_000)
        #expect(usage.percent == 40)
        #expect(usage.tokens == 400_000)
    }

    @Test("沒有 status line:用對話紀錄的 token 與上限")
    func progressOnly() throws {
        let progress = AgentProgress.latest(in: [Self.assistant(cacheRead: 100_000)], dialect: .claude)
        let usage = try #require(ContextUsage(progress: progress, status: nil))
        #expect(usage.tokens == 100_000)
        #expect(usage.percent == 50)
    }

    @Test("什麼都沒讀到是 nil;只有 token 沒有上限時只給 token")
    func nothingKnown() throws {
        #expect(ContextUsage(progress: AgentProgress(), status: nil) == nil)
        let status = ClaudeSessionStatus(sessionID: "s", contextPercent: nil, contextWindowSize: nil)
        #expect(ContextUsage(progress: AgentProgress(), status: status) == nil)
    }

    private static func assistant(cacheRead: Int) -> String {
        #"{"type":"assistant","message":{"role":"assistant","model":"claude-opus-4-5","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":0,"cache_read_input_tokens":\#(cacheRead),"cache_creation_input_tokens":0}},"uuid":"a1"}"#
    }
}
