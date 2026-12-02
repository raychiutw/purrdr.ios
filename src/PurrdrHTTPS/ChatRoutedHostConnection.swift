import Foundation
import PurrdrCore

/// SSH 主機的聊天操作改走主機服務(ADR-0018、#755):其餘操作仍走 `base`(SSH)。
///
/// 主機還沒裝主機服務或太舊(`HostServiceBridgeError.notInstalled`／`updateRequired`)時，聊天暫時沿用 SSH;
/// 主機服務回的其他錯誤(例如 `paneChanged`)原樣丟出，不改走 SSH 重送。
public struct ChatRoutedHostConnection: ForwardingHostConnection {
    public let base: any HostConnection
    /// 同一台主機的主機服務連線(SSH 橋接)。
    public let chat: any HostConnection

    public init(base: any HostConnection, chat: any HostConnection) {
        self.base = base
        self.chat = chat
    }

    private static func isServiceUnavailable(_ error: any Error) -> Bool {
        guard let bridgeError = error as? HostServiceBridgeError else { return false }
        return bridgeError == .notInstalled || bridgeError == .updateRequired
    }

    private func viaServiceOrSSH<Value: Sendable>(
        _ viaService: () async throws -> Value, orSSH viaSSH: () async throws -> Value
    ) async throws -> Value {
        do {
            return try await viaService()
        } catch where Self.isServiceUnavailable(error) {
            return try await viaSSH()
        }
    }

    public func checksSendExpectations() async -> Bool { await chat.checksSendExpectations() }

    public func sendKeys(paneID: String, keys: [String], expecting: SendExpectation) async throws {
        try await viaServiceOrSSH(
            { try await chat.sendKeys(paneID: paneID, keys: keys, expecting: expecting) },
            orSSH: { try await base.sendKeys(paneID: paneID, keys: keys, expecting: expecting) })
    }

    public func sendText(paneID: String, text: String, expecting: SendExpectation) async throws {
        try await viaServiceOrSSH(
            { try await chat.sendText(paneID: paneID, text: text, expecting: expecting) },
            orSSH: { try await base.sendText(paneID: paneID, text: text, expecting: expecting) })
    }

    public func sendPrompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply {
        try await viaServiceOrSSH(
            { try await chat.sendPrompt(target: target, text: text, wait: wait, expecting: expecting) },
            orSSH: { try await base.sendPrompt(target: target, text: text, wait: wait, expecting: expecting) })
    }

    public func readPaneScreen(paneID: String, lines: Int, format: PaneReadFormat) async throws -> String {
        try await viaServiceOrSSH(
            { try await chat.readPaneScreen(paneID: paneID, lines: lines, format: format) },
            orSSH: { try await base.readPaneScreen(paneID: paneID, lines: lines, format: format) })
    }

    public func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile {
        try await viaServiceOrSSH({ try await chat.locateTranscript(location) }, orSSH: { try await base.locateTranscript(location) })
    }

    public func readTranscriptWindow(path: String, end: Int, lines: Int, maxBytes: Int) async throws -> TranscriptChunk {
        try await viaServiceOrSSH(
            { try await chat.readTranscriptWindow(path: path, end: end, lines: lines, maxBytes: maxBytes) },
            orSSH: { try await base.readTranscriptWindow(path: path, end: end, lines: lines, maxBytes: maxBytes) })
    }

    public func openTranscript(_ location: TranscriptLocation, lines: Int, maxBytes: Int) async throws -> TranscriptOpening {
        try await viaServiceOrSSH(
            { try await chat.openTranscript(location, lines: lines, maxBytes: maxBytes) },
            orSSH: { try await base.openTranscript(location, lines: lines, maxBytes: maxBytes) })
    }

    public func readTranscriptTail(path: String, from cursor: Int, limit: Int, catchUp: Bool) async throws -> TranscriptTailRead {
        try await viaServiceOrSSH(
            { try await chat.readTranscriptTail(path: path, from: cursor, limit: limit, catchUp: catchUp) },
            orSSH: { try await base.readTranscriptTail(path: path, from: cursor, limit: limit, catchUp: catchUp) })
    }

    /// 主機服務不可用而一個事件都還沒送出時，換成 SSH 的追蹤。
    public func followTranscript(path: String, from cursor: Int, pace: TranscriptFollowPace) async -> AsyncThrowingStream<TranscriptFollowEvent, any Error> {
        let viaService = await chat.followTranscript(path: path, from: cursor, pace: pace)
        let base = base
        return AsyncThrowingStream { continuation in
            let forwarding = Task {
                var delivered = false
                do {
                    for try await event in viaService {
                        delivered = true
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch where !delivered && Self.isServiceUnavailable(error) {
                    let viaSSH = await base.followTranscript(path: path, from: cursor, pace: pace)
                    do {
                        for try await event in viaSSH { continuation.yield(event) }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in forwarding.cancel() }
        }
    }

    public func stopFollowingTranscript(path: String) async {
        await chat.stopFollowingTranscript(path: path)
        await base.stopFollowingTranscript(path: path)
    }
}
