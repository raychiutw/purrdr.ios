import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// SSH 主機的聊天(讀取、追蹤、送出、按鍵、問題卡)改走主機服務,其餘仍走 SSH(#755)。
@Suite("SSH 主機的聊天走主機服務", .timeLimit(.minutes(1)))
struct ChatRoutedHostConnectionTests {
    struct Fixture {
        let ssh = FakeHostConnection()
        let service = FakeHostConnection()
        var routed: ChatRoutedHostConnection { ChatRoutedHostConnection(base: ssh, chat: service) }
    }

    static let location = TranscriptLocation(locator: .claude, reference: .id("abc"), cwd: "/w")

    @Test("送出文字、按鍵、prompt 走主機服務，帶 session 比對")
    func sendsGoToHostService() async throws {
        let fixture = Fixture()
        await fixture.service.setChecksSendExpectations(true)
        await fixture.service.stub(.sendText)
        await fixture.service.stub(.sendKeys)
        await fixture.service.stub(.agentPrompt, PromptReply(writtenOnly: false))
        let expecting = SendExpectation(session: "s-1")

        try await fixture.routed.sendText(paneID: "w1:p1", text: "hi", expecting: expecting)
        try await fixture.routed.sendKeys(paneID: "w1:p1", keys: ["Enter"], expecting: expecting)
        _ = try await fixture.routed.sendPrompt(target: "w1:p1", text: "go", wait: nil, expecting: expecting)

        #expect(await fixture.service.typedCalls == ["sendText w1:p1 hi", "sendKeys w1:p1 Enter", "sendPrompt w1:p1 go"])
        #expect(await fixture.ssh.typedCalls.isEmpty)
        #expect(await fixture.routed.checksSendExpectations())
        #expect(await fixture.service.requests.allSatisfy { $0.contains("s-1") })
    }

    @Test("讀畫面(問題卡)與對話紀錄讀取走主機服務")
    func readsGoToHostService() async throws {
        let fixture = Fixture()
        await fixture.service.stub(.paneRead, "screen")
        await fixture.service.serveTranscript(.init(
            locate: { _ in TranscriptFile(path: "/t.jsonl", size: 10) },
            window: { _, _, _, _ in TranscriptChunk(start: 0, end: 10, lines: ["a"]) }))

        #expect(try await fixture.routed.readPaneScreen(paneID: "w1:p1", lines: 40, format: .text) == "screen")
        let opening = try await fixture.routed.openTranscript(Self.location, lines: 10, maxBytes: 100)

        #expect(opening.file.path == "/t.jsonl")
        #expect(await fixture.service.typedCalls.count == 3)
        #expect(await fixture.ssh.typedCalls.isEmpty)
    }

    @Test("追蹤對話紀錄走主機服務")
    func followGoesToHostService() async {
        let fixture = Fixture()
        _ = await fixture.routed.followTranscript(path: "/t.jsonl", from: 5, pace: TranscriptFollowPace(interval: .seconds(1)))

        #expect(await fixture.service.transcriptFollowOpenings.map(\.path) == ["/t.jsonl"])
        #expect(await fixture.ssh.transcriptFollowOpenings.isEmpty)
    }

    @Test("聊天以外的操作仍走 SSH")
    func otherOperationsStayOnSSH() async throws {
        let fixture = Fixture()
        await fixture.ssh.stub(.tabClose)
        await fixture.ssh.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))

        try await fixture.routed.closeTab("w1:t1")
        _ = try await fixture.routed.readSnapshot()

        #expect(await fixture.ssh.typedCalls.count == 2)
        #expect(await fixture.service.typedCalls.isEmpty)
    }

    @Test("主機服務被拒的錯誤(例如 session 變了)照樣丟出，不改走 SSH 重送")
    func serviceErrorsAreNotRetriedOverSSH() async {
        let fixture = Fixture()
        await fixture.service.stub(.sendText, failure: HostServiceError.paneChanged)

        await #expect(throws: HostServiceError.paneChanged) {
            try await fixture.routed.sendText(paneID: "w1:p1", text: "hi", expecting: .none)
        }
        #expect(await fixture.ssh.typedCalls.isEmpty)
    }

    @Test("主機還沒裝主機服務或太舊時，聊天暫時沿用 SSH", arguments: [HostServiceBridgeError.notInstalled, .updateRequired])
    func fallsBackToSSHWhenServiceUnavailable(unavailable: HostServiceBridgeError) async throws {
        let fixture = Fixture()
        await fixture.service.stub(.sendText, failure: unavailable)
        await fixture.service.stub(.paneRead, failure: unavailable)
        await fixture.ssh.stub(.sendText)
        await fixture.ssh.stub(.paneRead, "ssh screen")

        try await fixture.routed.sendText(paneID: "w1:p1", text: "hi", expecting: .none)
        let screen = try await fixture.routed.readPaneScreen(paneID: "w1:p1", lines: 40, format: .text)

        #expect(screen == "ssh screen")
        #expect(await fixture.ssh.typedCalls == ["sendText w1:p1 hi", "readPaneScreen w1:p1 40 text"])
    }

    @Test("追蹤時主機服務不可用而還沒有事件，改追蹤 SSH")
    func followFallsBackToSSH() async throws {
        let unavailable = ScriptedFollowConnection { .init { $0.finish(throwing: HostServiceBridgeError.notInstalled) } }
        let viaSSH = ScriptedFollowConnection { .init { $0.yield(.replaced(size: 9)); $0.finish() } }
        let routed = ChatRoutedHostConnection(base: viaSSH, chat: unavailable)

        var events: [TranscriptFollowEvent] = []
        for try await event in await routed.followTranscript(path: "/t.jsonl", from: 5, pace: TranscriptFollowPace(interval: .seconds(1))) {
            events.append(event)
        }

        #expect(events == [.replaced(size: 9)])
    }

    @Test("追蹤已送出事件後才失敗，錯誤原樣丟出，不改追蹤 SSH")
    func followErrorAfterEventsIsNotRetried() async throws {
        let failing = ScriptedFollowConnection {
            .init { $0.yield(.replaced(size: 1)); $0.finish(throwing: HostServiceBridgeError.notInstalled) }
        }
        let viaSSH = ScriptedFollowConnection { .init { $0.yield(.replaced(size: 9)); $0.finish() } }
        let routed = ChatRoutedHostConnection(base: viaSSH, chat: failing)

        var events: [TranscriptFollowEvent] = []
        await #expect(throws: HostServiceBridgeError.notInstalled) {
            for try await event in await routed.followTranscript(path: "/t.jsonl", from: 5, pace: TranscriptFollowPace(interval: .seconds(1))) {
                events.append(event)
            }
        }

        #expect(events == [.replaced(size: 1)])
    }
}

/// 追蹤的事件由測試給的腳本產生，其餘操作不會被呼叫。
private struct ScriptedFollowConnection: ForwardingHostConnection {
    let base: any HostConnection = FakeHostConnection()
    let script: @Sendable () -> AsyncThrowingStream<TranscriptFollowEvent, any Error>

    init(script: @escaping @Sendable () -> AsyncThrowingStream<TranscriptFollowEvent, any Error>) {
        self.script = script
    }

    func followTranscript(path: String, from cursor: Int, pace: TranscriptFollowPace) async -> AsyncThrowingStream<TranscriptFollowEvent, any Error> {
        script()
    }
}
