import Crypto
import Foundation
import PurrdrCore

/// 在一條位元組通道(SSH exec 的 stdin／stdout)上跑的 WebSocket client(RFC 6455)。
///
/// 只收送文字訊息、不協商擴充(壓縮)。主機服務的 ping 自動回 pong;close 回一個 close 框架後交出 `.closed`。
actor BridgedWebSocket: WebSocketSession {
    private let exec: any ExecSession
    private var reading: Task<Void, Never>?
    private var received = Data()
    private var stderrHead = Data()

    private enum Phase {
        case upgrading(expectedAccept: String)
        case open
        case ended
    }

    private var phase: Phase
    private var upgradeOutcome: Result<Void, any Error>?
    private var upgradeWaiter: CheckedContinuation<Void, any Error>?
    /// 還沒交出去的訊息與等訊息的呼叫端。
    private var inbox: [WebSocketMessage] = []
    private var receivers: [(id: UUID, continuation: CheckedContinuation<WebSocketMessage, any Error>)] = []
    private var pongWaiters: [CheckedContinuation<Void, any Error>] = []
    /// 分段訊息(continuation)組到一半的內容。
    private var fragments: Data?
    private var sentClose = false

    private init(exec: any ExecSession, expectedAccept: String) {
        self.exec = exec
        phase = .upgrading(expectedAccept: expectedAccept)
    }

    /// 送升級請求、等 101 回應;`timeout` 內沒等到以 `unreachable` 失敗。失敗時關掉 exec。
    static func upgrade(
        over exec: any ExecSession, bearerToken: String, timeout: Duration, sleep: @escaping Sleep
    ) async throws -> BridgedWebSocket {
        let key = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
        let socket = BridgedWebSocket(exec: exec, expectedAccept: WebSocketFrames.accept(for: key))
        do {
            try await socket.performUpgrade(request: WebSocketFrames.upgradeRequest(key: key, bearerToken: bearerToken), timeout: timeout, sleep: sleep)
            return socket
        } catch {
            await socket.close()
            throw error
        }
    }

    private func performUpgrade(request: Data, timeout: Duration, sleep: @escaping Sleep) async throws {
        reading = Task { await self.readUntilEnd() }
        let timer = Task {
            try? await sleep(timeout)
            self.finishUpgrade(.failure(HostServiceError.unreachable))
        }
        defer { timer.cancel() }
        // 橋接可能一啟動就結束(主機服務沒在跑、沒裝):寫入失敗時以讀取端看到的結束碼為準。
        try? await exec.write(request)
        try await withCheckedThrowingContinuation { continuation in
            if let upgradeOutcome { return continuation.resume(with: upgradeOutcome) }
            upgradeWaiter = continuation
        }
    }

    private func finishUpgrade(_ outcome: Result<Void, any Error>) {
        guard upgradeOutcome == nil else { return }
        upgradeOutcome = outcome
        if case .success = outcome { phase = .open }
        upgradeWaiter?.resume(with: outcome)
        upgradeWaiter = nil
    }

    /// 正在等下一則訊息的 `receive` 數(測試用:確認等待已登記)。
    var waitingReceiverCount: Int { receivers.count }

    // MARK: - WebSocketSession

    func send(_ text: String) async throws {
        try await write(opcode: .text, payload: Data(text.utf8))
    }

    func receive() async throws -> WebSocketMessage {
        if !inbox.isEmpty { return inbox.removeFirst() }
        if case .ended = phase { return .closed(code: nil) }
        let receiverID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled { return continuation.resume(throwing: CancellationError()) }
                receivers.append((receiverID, continuation))
            }
        } onCancel: {
            Task { await self.cancelReceive(receiverID) }
        }
    }

    /// 取消的 receive 不再等，之後到的訊息留給下一個 receive。
    private func cancelReceive(_ receiverID: UUID) {
        guard let index = receivers.firstIndex(where: { $0.id == receiverID }) else { return }
        receivers.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    func sendPing() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            pongWaiters.append(continuation)
            Task { await self.writePing() }
        }
    }

    func close() async {
        if case .open = phase, !sentClose {
            sentClose = true
            try? await exec.write(WebSocketFrames.frame(opcode: .close, payload: WebSocketFrames.closePayload(code: 1000)))
        }
        end()
        reading?.cancel()
        await exec.close()
    }

    // MARK: - 內部

    private func writePing() async {
        do {
            try await write(opcode: .ping, payload: Data("purrdr".utf8))
        } catch {
            let waiters = pongWaiters
            pongWaiters = []
            for waiter in waiters { waiter.resume(throwing: error) }
        }
    }

    private func write(opcode: WebSocketFrames.Opcode, payload: Data) async throws {
        guard case .open = phase else { throw HostServiceError.connectionLost }
        do {
            try await exec.write(WebSocketFrames.frame(opcode: opcode, payload: payload))
        } catch {
            throw HostServiceError.connectionLost
        }
    }

    private func readUntilEnd() async {
        var exitCode: Int32?
        do {
            for try await output in exec.output {
                switch output {
                case .stdout(let data):
                    try consume(data)
                case .stderr(let data):
                    // 只留開頭給錯誤訊息用。
                    if stderrHead.count < 2_048 { stderrHead.append(data.prefix(2_048 - stderrHead.count)) }
                case .exit(let code, _):
                    exitCode = code
                }
            }
        } catch {
            // 通道層失敗：沒有結束碼時 `exitError` 回 `connectionLost`。
        }
        finishUpgrade(.failure(Self.exitError(exitCode, stderr: String(decoding: stderrHead, as: UTF8.self))))
        end()
    }

    /// 升級前就結束的橋接:依結束碼換成明確的錯誤。
    static func exitError(_ exitCode: Int32?, stderr: String) -> any Error {
        let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let exitCode else { return HostServiceError.connectionLost }
        if exitCode == HostServiceCommand.notRunningExitCode { return HostServiceError.hostServiceNotRunning }
        if exitCode == HostServiceCommand.notFoundExitCode { return HostServiceBridgeError.notInstalled }
        if exitCode == HostServiceCommand.usageExitCode, message.contains("unknown") { return HostServiceBridgeError.updateRequired }
        return HostServiceBridgeError.failed(exitCode: exitCode, message: message)
    }

    private func consume(_ data: Data) throws {
        received.append(data)
        if case .upgrading(let expectedAccept) = phase {
            guard let headEnd = received.firstRange(of: Data("\r\n\r\n".utf8)) else { return }
            let head = String(decoding: received[..<headEnd.lowerBound], as: UTF8.self)
            received.removeSubrange(..<headEnd.upperBound)
            guard WebSocketFrames.isUpgradeAccepted(head, expectedAccept: expectedAccept) else {
                finishUpgrade(.failure(HostServiceError.notHostService))
                return
            }
            finishUpgrade(.success(()))
        }
        guard case .open = phase else { return }
        while let frame = try WebSocketFrames.takeFrame(from: &received) {
            handle(frame)
        }
    }

    private func handle(_ frame: WebSocketFrames.Frame) {
        switch frame.opcode {
        case .text, .binary:
            if frame.fin { deliver(.text(String(decoding: frame.payload, as: UTF8.self))) } else { fragments = frame.payload }
        case .continuation:
            guard var collected = fragments else { return }
            collected.append(frame.payload)
            if frame.fin {
                fragments = nil
                deliver(.text(String(decoding: collected, as: UTF8.self)))
            } else {
                fragments = collected
            }
        case .ping:
            let payload = frame.payload
            Task { try? await self.write(opcode: .pong, payload: payload) }
        case .pong:
            let waiters = pongWaiters
            pongWaiters = []
            for waiter in waiters { waiter.resume() }
        case .close:
            let code = frame.payload.count >= 2 ? Int(frame.payload[0]) << 8 | Int(frame.payload[1]) : nil
            if !sentClose {
                sentClose = true
                let reply = WebSocketFrames.frame(opcode: .close, payload: frame.payload.prefix(2))
                Task { try? await self.exec.write(reply) }
            }
            deliver(.closed(code: code))
            phase = .ended
        }
    }

    private func deliver(_ message: WebSocketMessage) {
        if receivers.isEmpty {
            inbox.append(message)
        } else {
            receivers.removeFirst().continuation.resume(returning: message)
        }
    }

    /// 通道結束：等訊息的拿到 `.closed`,等 pong 的以 `connectionLost` 失敗。
    private func end() {
        phase = .ended
        let waiting = receivers
        receivers = []
        for receiver in waiting { receiver.continuation.resume(returning: .closed(code: nil)) }
        let pongs = pongWaiters
        pongWaiters = []
        for waiter in pongs { waiter.resume(throwing: HostServiceError.connectionLost) }
    }
}

/// RFC 6455 的框架與升級請求。client 送出的框架一律遮罩;伺服器的框架不遮罩。
enum WebSocketFrames {
    enum Opcode: UInt8 {
        case continuation = 0x0
        case text = 0x1
        case binary = 0x2
        case close = 0x8
        case ping = 0x9
        case pong = 0xA
    }

    struct Frame {
        var fin: Bool
        var opcode: Opcode
        var payload: Data
    }

    static let acceptGUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

    static func accept(for key: String) -> String {
        Data(Insecure.SHA1.hash(data: Data((key + acceptGUID).utf8))).base64EncodedString()
    }

    /// 橋接只接 127.0.0.1 的主機服務;路徑與 HTTPS 的 `webSocketURL` 相同。
    static func upgradeRequest(key: String, bearerToken: String) -> Data {
        let lines = [
            "GET /v1/ws HTTP/1.1",
            "Host: 127.0.0.1",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: \(key)",
            "Sec-WebSocket-Version: 13",
            "Authorization: Bearer \(bearerToken)",
        ]
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    static func isUpgradeAccepted(_ head: String, expectedAccept: String) -> Bool {
        let lines = head.components(separatedBy: "\r\n")
        guard let status = lines.first?.split(separator: " "), status.count >= 2, status[1] == "101" else { return false }
        let accept = lines.dropFirst().lazy.compactMap { line -> String? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "sec-websocket-accept" else { return nil }
            return parts[1].trimmingCharacters(in: .whitespaces)
        }.first
        return accept == expectedAccept
    }

    static func closePayload(code: UInt16) -> Data {
        Data([UInt8(code >> 8), UInt8(code & 0xFF)])
    }

    /// 遮罩過的 client 框架(單一框架、FIN)。
    static func frame(opcode: Opcode, payload: Data) -> Data {
        var frame = Data([0x80 | opcode.rawValue])
        if payload.count < 126 {
            frame.append(0x80 | UInt8(payload.count))
        } else if payload.count <= 0xFFFF {
            frame.append(0x80 | 126)
            frame.append(contentsOf: [UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)])
        } else {
            frame.append(0x80 | 127)
            frame.append(contentsOf: (0..<8).reversed().map { UInt8(truncatingIfNeeded: UInt64(payload.count) >> (UInt64($0) * 8)) })
        }
        let mask = (0..<4).map { _ in UInt8.random(in: .min ... .max) }
        frame.append(contentsOf: mask)
        frame.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset & 3] })
        return frame
    }

    /// 從緩衝區取出一個完整的伺服器框架;還不完整回 `nil`(緩衝區不動)。
    static func takeFrame(from buffer: inout Data) throws -> Frame? {
        let bytes = [UInt8](buffer.prefix(14))
        guard bytes.count >= 2 else { return nil }
        guard let opcode = Opcode(rawValue: bytes[0] & 0x0F) else { throw HostServiceError.unexpectedResponse }
        let masked = bytes[1] & 0x80 != 0
        var headerLength = 2
        var length = UInt64(bytes[1] & 0x7F)
        if length == 126 {
            guard bytes.count >= 4 else { return nil }
            length = UInt64(bytes[2]) << 8 | UInt64(bytes[3])
            headerLength = 4
        } else if length == 127 {
            guard bytes.count >= 10 else { return nil }
            length = bytes[2..<10].reduce(0) { $0 << 8 | UInt64($1) }
            headerLength = 10
        }
        let maskLength = masked ? 4 : 0
        guard length <= UInt64(Int.max - headerLength - maskLength) else { throw HostServiceError.unexpectedResponse }
        let total = headerLength + maskLength + Int(length)
        guard buffer.count >= total else { return nil }
        let start = buffer.startIndex
        var payload = Data(buffer[(start + headerLength + maskLength)..<(start + total)])
        if masked {
            let mask = [UInt8](buffer[(start + headerLength)..<(start + headerLength + 4)])
            payload = Data(payload.enumerated().map { $0.element ^ mask[$0.offset & 3] })
        }
        buffer.removeSubrange(start..<(start + total))
        return Frame(fin: bytes[0] & 0x80 != 0, opcode: opcode, payload: payload)
    }
}
