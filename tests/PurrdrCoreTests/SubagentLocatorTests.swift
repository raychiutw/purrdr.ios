import Foundation
import PurrdrCore
import Testing

/// subagent 與 workflow 的路徑規則(行為規格 §4.6、F10「Subagent 畫面」、R-W02)。
/// 找 subagent 檔、讀委派的行由主機服務做(#783,測試在主機端與 HTTPS 的契約測試);這裡只留 app 端的純路徑規則。
@Suite("Subagent 檔定位")
struct SubagentLocatorTests {
    @Test("session 資料夾：對話紀錄去掉 .jsonl;subagent 對話紀錄取 /subagents/ 之前的部分(subagent 的 subagent 平放在同一個主 session 下)")
    func sessionFolderOfTranscript() {
        #expect(ClaudeTranscript.sessionFolder(ofTranscript: "/Users/demo/.claude/projects/p/s1.jsonl") == "/Users/demo/.claude/projects/p/s1")
        #expect(ClaudeTranscript.sessionFolder(ofTranscript: "/Users/demo/.claude/projects/p/s1/subagents/agent-a1.jsonl") == "/Users/demo/.claude/projects/p/s1")
        #expect(ClaudeTranscript.sessionFolder(ofTranscript: "/Users/demo/.claude/projects/p/s1/subagents/workflows/wf_1/agent-a2.jsonl") == "/Users/demo/.claude/projects/p/s1")
    }

    @Test("workflow 裡 agent 的對話紀錄路徑:<session>/subagents/workflows/<runId>/agent-<id>.jsonl;id 不安全就沒有")
    func workflowAgentPath() {
        #expect(ClaudeTranscript.workflowAgentTranscript(sessionFolder: "/s", runID: "wf_1", agentID: "a2") == "/s/subagents/workflows/wf_1/agent-a2.jsonl")
        #expect(ClaudeTranscript.workflowAgentTranscript(sessionFolder: "/s", runID: "../wf", agentID: "a2") == nil)
    }
}
