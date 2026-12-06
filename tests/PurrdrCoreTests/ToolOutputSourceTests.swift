import Foundation
import PurrdrCore
import Testing

/// #901:被摘錄截斷的工具結果帶 `source`,時間軸記在呼叫步驟上,供「讀取全文」用。
@Suite("工具輸出:截斷來源")
struct ToolOutputSourceTests {
    @Test("解碼:truncated 且有 source 才記來源")
    func decodingRequiresBothFields() {
        func part(_ json: String) -> TranscriptPart? {
            JournalMessageDecoder.decode(#"{"id":"m","role":"user","parts":[\#(json)]}"#)?.parts.first
        }
        #expect(part(#"{"type":"toolResult","callId":"t","text":"x","truncated":true,"source":"v1.2"}"#)
            == .toolResult(callID: "t", text: "x", isError: false, source: "v1.2"))
        #expect(part(#"{"type":"toolResult","callId":"t","text":"x","truncated":true}"#)
            == .toolResult(callID: "t", text: "x", isError: false, source: nil))
        #expect(part(#"{"type":"toolResult","callId":"t","text":"x","source":"v1.2"}"#)
            == .toolResult(callID: "t", text: "x", isError: false, source: nil))
        #expect(part(#"{"type":"toolResult","callId":"t","text":"x","truncated":true,"source":""}"#)
            == .toolResult(callID: "t", text: "x", isError: false, source: nil))
    }

    @Test("編碼再解碼:來源保留")
    func encodingRoundTrips() {
        let message = TranscriptMessage(id: "m", role: .user, date: nil, parts: [.toolResult(callID: "t", text: "x", isError: false, source: "v1.2")])
        let json = ConversationMessageEncoder.encode(message)
        #expect(JournalMessageDecoder.decode(json) == message)
    }

    @Test("時間軸:結果的來源記在呼叫步驟上,沒截斷的沒有")
    func timelineKeepsSource() {
        let messages = [
            TranscriptMessage(id: "c", role: .assistant, date: nil, parts: [
                .toolCall(id: "a", name: "Bash", input: "cat big", path: nil), .toolCall(id: "b", name: "Bash", input: "echo", path: nil)]),
            TranscriptMessage(id: "r", role: .user, date: nil, parts: [
                .toolResult(callID: "a", text: "head", isError: false, source: "v1.src"), .toolResult(callID: "b", text: "ok", isError: false)]),
        ]
        guard case .toolRun(let run)? = Conversation.items(from: messages).first else { Issue.record("沒有工具串"); return }
        var sources: [String?] = []
        for step in run.steps { if case .call(let call) = step.kind { sources.append(call.fullOutputSource) } }
        #expect(sources == ["v1.src", nil])
    }
}
