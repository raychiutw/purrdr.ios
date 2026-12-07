import Foundation
import PurrdrCore

/// 登入 Shell 經主機服務(purrdr.host#208、ADR-0010):SSH 主機經橋接、HTTPS 主機直連,同一份實作。
/// `shell.*` 的推送以 `shell_id` 識別,由 `HostServiceSession.observeShells()` 分給各連線自己篩。
extension HTTPSHostConnection: LoginShellHosting {
    static let loginShellFeature = "login_shell"

    public func supportsLoginShell() async throws -> Bool {
        try await withDeadline(HostCommandDeadline.standard) {
            try await self.hostServiceInfo().features?.contains(Self.loginShellFeature) == true
        }
    }

    public func openLoginShell(columns: Int, rows: Int) async throws -> LoginShellConnection {
        guard try await supportsLoginShell() else { throw HostServiceError.unsupported(Self.loginShellFeature) }
        let session = try await liveSession()
        let (observerID, messages) = await session.observeShells()
        do {
            let reply = try await withDeadline(HostCommandDeadline.standard) {
                try await self.send(on: session) { .shellOpen(.init(requestId: $0, columns: columns, rows: rows)) }
            }
            guard case .shellOpenResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
            return makeLoginShell(id: result.shellId, session: session, observerID: observerID, messages: messages, replay: nil)
        } catch {
            await session.stopObservingShells(observerID)
            throw error
        }
    }

    public func attachLoginShell(id: String, columns: Int, rows: Int) async throws -> LoginShellConnection {
        guard try await supportsLoginShell() else { throw HostServiceError.unsupported(Self.loginShellFeature) }
        let session = try await liveSession()
        let (observerID, messages) = await session.observeShells()
        do {
            let replay = try await withDeadline(HostCommandDeadline.standard) {
                try await Self.readAttachReplay(session: session, id: id, columns: columns, rows: rows)
            }
            return makeLoginShell(id: id, session: session, observerID: observerID, messages: messages, replay: replay)
        } catch {
            await session.stopObservingShells(observerID)
            noteEnding(error, of: session)
            throw error
        }
    }

    public func listLoginShells() async throws -> [LoginShellSummary] {
        guard try await supportsLoginShell() else { throw HostServiceError.unsupported(Self.loginShellFeature) }
        let session = try await liveSession()
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.send(on: session) { .shellList(.init(requestId: $0)) }
        }
        guard case .shellListResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.shells.map { LoginShellSummary(id: $0.shellId, openedAt: $0.openedAt, attached: $0.attached) }
    }

    public func closeLoginShell(id: String) async throws {
        guard try await supportsLoginShell() else { throw HostServiceError.unsupported(Self.loginShellFeature) }
        let session = try await liveSession()
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.send(on: session) { .shellClose(.init(requestId: $0, shellId: id)) }
        }
        guard case .shellCloseResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    /// `shell.attach.result` 之後是重播分塊與結束標記(分塊 index 要從 0 連續、數量一致,否則視為不完整)。
    private static func readAttachReplay(
        session: HostServiceSession, id: String, columns: Int, rows: Int
    ) async throws -> (TerminalReplay, LoginShellInputModes) {
        let replies = try await session.requestReplies { .shellAttach(.init(requestId: $0, shellId: id, columns: columns, rows: rows)) }
        var attached = false
        var bytes = Data()
        var chunks = 0
        for try await message in replies {
            switch message {
            case .shellAttachResult:
                attached = true
            case .paneTerminalReplayChunk(let chunk):
                guard attached, chunk.index == chunks, let decoded = Data(base64Encoded: chunk.bytes) else { throw HostServiceError.unexpectedResponse }
                bytes.append(decoded)
                chunks += 1
            case .paneTerminalReplayEnd(let end):
                guard attached, end.chunks == chunks else { throw HostServiceError.unexpectedResponse }
                let modes = LoginShellInputModes(
                    applicationCursor: end.applicationCursor, applicationKeypad: end.applicationKeypad,
                    kittyKeyboardFlags: end.kittyKeyboardFlags ?? 0, bracketedPaste: end.bracketedPaste, altScreen: end.altScreen)
                return (TerminalReplay(columns: end.width, rows: end.height, bytes: bytes), modes)
            case .errorMessage(let error):
                throw Self.error(for: error)
            default:
                continue
            }
        }
        throw HostServiceError.unexpectedResponse
    }

    private func makeLoginShell(
        id: String, session: HostServiceSession, observerID: UUID, messages: HostServiceSession.Messages,
        replay: (TerminalReplay, LoginShellInputModes)?
    ) -> LoginShellConnection {
        let (events, continuation) = AsyncStream<LoginShellEvent>.makeStream()
        if let replay {
            continuation.yield(.replay(replay.0))
            continuation.yield(.inputModes(replay.1))
        }
        let relay = Task {
            do {
                for try await message in messages {
                    switch message {
                    case .shellOutput(let output) where output.shellId == id:
                        if let data = Data(base64Encoded: output.bytes) { continuation.yield(.output(data)) }
                    case .shellInputModes(let modes) where modes.shellId == id:
                        continuation.yield(.inputModes(LoginShellInputModes(
                            applicationCursor: modes.applicationCursor, applicationKeypad: modes.applicationKeypad,
                            kittyKeyboardFlags: modes.kittyKeyboardFlags, bracketedPaste: modes.bracketedPaste, altScreen: modes.altScreen)))
                    case .shellDetached(let detached) where detached.shellId == id:
                        continuation.yield(.detached(reason: detached.reason))
                        continuation.finish()
                        return
                    case .shellClosed(let closed) where closed.shellId == id:
                        continuation.yield(.closed(reason: closed.reason, exitCode: closed.exitCode))
                        continuation.finish()
                        return
                    default:
                        continue
                    }
                }
            } catch {}
            // 沒有 shell.closed 就結束:連線斷了,Shell 仍在主機上,可以再 attach。
            continuation.yield(.disconnected)
            continuation.finish()
        }
        continuation.onTermination = { _ in
            relay.cancel()
            Task { await session.stopObservingShells(observerID) }
        }
        let transport = HostServiceLoginShellTransport(connection: self, session: session, shellID: id, finish: { continuation.finish() })
        return LoginShellConnection(id: id, events: events, transport: transport)
    }
}

/// 登入 Shell 的輸入以主機服務協定送出;輸入與調整尺寸不等回應。
struct HostServiceLoginShellTransport: LoginShellTransport {
    let connection: HTTPSHostConnection
    let session: HostServiceSession
    let shellID: String
    /// 結束事件串流(放開或關閉之後不再收這個 shell 的訊息)。
    let finish: @Sendable () -> Void

    func send(bytes: Data) async throws {
        try await session.post(.shellInput(.init(shellId: shellID, bytes: bytes.base64EncodedString())))
    }

    func resize(columns: Int, rows: Int) async throws {
        try await session.post(.shellResize(.init(shellId: shellID, columns: columns, rows: rows)))
    }

    func detach() async {
        try? await session.post(.shellDetach(.init(shellId: shellID)))
        finish()
    }

    func close() async throws {
        let shellID = shellID
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) {
            try await connection.send(on: session) { .shellClose(.init(requestId: $0, shellId: shellID)) }
        }
        guard case .shellCloseResult = reply else { throw HostServiceError.unexpectedResponse }
    }
}
