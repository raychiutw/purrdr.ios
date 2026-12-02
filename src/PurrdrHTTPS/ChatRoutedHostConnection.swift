import Foundation
import PurrdrCore

/// SSH 主機的聊天操作改走主機服務(ADR-0018、#755):其餘操作仍走 `base`(SSH)。
///
/// 主機服務沒裝、太舊或連不上時不退回 SSH:錯誤原樣丟出，由畫面提示安裝或更新(#752 決定)。
public struct ChatRoutedHostConnection: ForwardingHostConnection {
    public let base: any HostConnection
    /// 同一台主機的主機服務連線(SSH 橋接)。
    public let chat: any HostConnection

    public init(base: any HostConnection, chat: any HostConnection) {
        self.base = base
        self.chat = chat
    }

    public func checksSendExpectations() async -> Bool { await chat.checksSendExpectations() }

    public func sendKeys(paneID: String, keys: [String], expecting: SendExpectation) async throws {
        try await chat.sendKeys(paneID: paneID, keys: keys, expecting: expecting)
    }

    public func sendText(paneID: String, text: String, expecting: SendExpectation) async throws {
        try await chat.sendText(paneID: paneID, text: text, expecting: expecting)
    }

    public func sendPrompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply {
        try await chat.sendPrompt(target: target, text: text, wait: wait, expecting: expecting)
    }

    public func readPaneScreen(paneID: String, lines: Int, format: PaneReadFormat) async throws -> String {
        try await chat.readPaneScreen(paneID: paneID, lines: lines, format: format)
    }

    public func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile {
        try await chat.locateTranscript(location)
    }

    public func readTranscriptWindow(path: String, end: Int, lines: Int, maxBytes: Int) async throws -> TranscriptChunk {
        try await chat.readTranscriptWindow(path: path, end: end, lines: lines, maxBytes: maxBytes)
    }

    public func openTranscript(_ location: TranscriptLocation, lines: Int, maxBytes: Int) async throws -> TranscriptOpening {
        try await chat.openTranscript(location, lines: lines, maxBytes: maxBytes)
    }

    public func readTranscriptTail(path: String, from cursor: Int, limit: Int, catchUp: Bool) async throws -> TranscriptTailRead {
        try await chat.readTranscriptTail(path: path, from: cursor, limit: limit, catchUp: catchUp)
    }

    public func followTranscript(path: String, from cursor: Int, pace: TranscriptFollowPace) async -> AsyncThrowingStream<TranscriptFollowEvent, any Error> {
        await chat.followTranscript(path: path, from: cursor, pace: pace)
    }

    public func stopFollowingTranscript(path: String) async {
        await chat.stopFollowingTranscript(path: path)
    }
}
