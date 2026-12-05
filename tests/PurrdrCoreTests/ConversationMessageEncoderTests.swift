import Foundation
import PurrdrCore
import Testing

/// `TranscriptMessage` 換成主機服務訊息 JSON(Demo 主機與測試替身扮演主機用);與 `JournalMessageDecoder` 互為反向。
@Suite("聊天通道訊息編碼", .timeLimit(.minutes(1)))
struct ConversationMessageEncoderTests {
    private static func roundTrip(_ message: TranscriptMessage) -> TranscriptMessage? {
        JournalMessageDecoder.decode(ConversationMessageEncoder.encode(message))
    }

    @Test("信封:id、角色、毫秒時間、sidechain 旗標原樣來回")
    func envelopeRoundTrips() throws {
        let date = Date(timeIntervalSince1970: 1_794_614_145.792)
        let message = TranscriptMessage(id: "m1", role: .assistant, date: date, isSidechain: true, parts: [.text("你好")])

        let decoded = try #require(Self.roundTrip(message))

        #expect(decoded.id == "m1")
        #expect(decoded.role == .assistant)
        #expect(decoded.isSidechain)
        #expect(decoded.parts == [.text("你好")])
        #expect(abs(try #require(decoded.date).timeIntervalSince1970 - date.timeIntervalSince1970) < 0.001)
    }

    @Test("沒有時間的訊息不帶 date")
    func missingDateStaysMissing() throws {
        let decoded = try #require(Self.roundTrip(TranscriptMessage(id: "m", role: .user, date: nil, parts: [])))

        #expect(decoded.date == nil)
        #expect(!decoded.isSidechain)
    }

    @Test("每種片段來回後相同")
    func everyPartRoundTrips() throws {
        let parts: [TranscriptPart] = [
            .text("文字"), .thinking("想一想"), .note("註記"),
            .toolCall(id: "t1", name: "Bash", input: "ls", path: "/Users/demo/a.swift"),
            .toolCall(id: nil, name: "Read", input: "", path: nil),
            .toolResult(callID: "t1", text: "ok", isError: true), .toolResult(callID: nil, text: "", isError: false),
            .skill(name: "tdd"), .interruption(.stopped), .interruption(.toolNotRun), .images(2),
            .handBack(from: "agent-1", report: "完成"), .shellInput("ls -la"),
            .shellOutput(ShellOutput(stdout: "a", stderr: "b", isTruncated: true)),
            .delegation(DelegationCall(
                kind: .workflow, callID: "w1", title: "審查", detail: "細節", agentType: "Explore", model: "sonnet", isBackground: true)),
            .taskNotification(TaskNotification(
                taskID: "a1", callID: "c1", status: "completed", summary: "摘要", result: "結果", tokens: 10, toolUses: 2, durationMs: 300)),
            .agentFile(AgentFileReference(
                origin: .edited, path: "/Users/demo/x.swift",
                snapshot: .edit(AgentFileEdit(
                    hunks: [AgentFileHunk(oldStart: 1, oldLines: 2, newStart: 1, newLines: 3, lines: [" a", "+b"])], addedLines: 1, removedLines: 0,
                    isTruncated: true)),
                byteCount: 42, mediaType: "text/plain", pixelSize: ImagePixelSize(width: 3, height: 4))),
            .agentFile(AgentFileReference(origin: .created, path: "/Users/demo/y.txt", snapshot: .content("內容", isTruncated: false))),
        ]
        let message = TranscriptMessage(id: "m", role: .assistant, date: nil, parts: parts)

        let decoded = try #require(Self.roundTrip(message))

        #expect(decoded.parts == parts)
    }
}
