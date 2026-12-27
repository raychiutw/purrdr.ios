import Crypto
import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 橋接上的 WebSocket(RFC 6455):以記憶體裡的 exec 扮演主機服務，逐位元組檢查框架。
@Suite("SSH 橋接的 WebSocket 框架")
struct SSHBridgeWebSocketTests {
    /// 測試這一端：讀 app 送來的位元組、回伺服器框架。
    final class Peer: @unchecked Sendable {
        let exec = ScriptedExecSession()
        private var iterator: AsyncStream<Data>.Iterator
        private var buffer = Data()

        init() {
            iterator = exec.stdin.makeAsyncIterator()
        }

        /// 讀到 `count` 個位元組。
        func read(_ count: Int) async throws -> Data {
            while buffer.count < count {
                guard let chunk = await iterator.next() else { throw CancellationError() }
                buffer.append(chunk)
            }
            let head = buffer.prefix(count)
            buffer.removeFirst(count)
            return Data(head)
        }

        /// 讀到 HTTP 標頭結束。
        func readRequestHead() async throws -> String {
            var head = Data()
            while head.suffix(4) != Data("\r\n\r\n".utf8) { head.append(try await read(1)) }
            return String(decoding: head, as: UTF8.self)
        }

        /// 回 101 與正確的 `Sec-WebSocket-Accept`。
        func acceptUpgrade(acceptOverride: String? = nil) async throws -> String {
            let request = try await readRequestHead()
            let key = try #require(try Self.header("Sec-WebSocket-Key", in: request))
            let accept = acceptOverride ?? Self.accept(for: key)
            exec.sendStdout(Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8))
            return request
        }

        static func header(_ name: String, in request: String) throws -> String? {
            for line in request.split(separator: "\r\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2, try parts.element(at: 0).lowercased() == name.lowercased() { return try parts.element(at: 1).trimmingCharacters(in: .whitespaces) }
            }
            return nil
        }

        static func accept(for key: String) -> String {
            Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        }

        /// 讀一個 app 送來的框架(一定有遮罩)並解開。
        func readFrame() async throws -> (fin: Bool, opcode: UInt8, masked: Bool, payload: Data) {
            let head = try await read(2)
            let fin = try head.element(at: 0) & 0x80 != 0
            let opcode = try head.element(at: 0) & 0x0F
            let masked = try head.element(at: 1) & 0x80 != 0
            var length = try Int(head.element(at: 1) & 0x7F)
            if length == 126 {
                let extended = try await read(2)
                length = try Int(extended.element(at: 0)) << 8 | Int(extended.element(at: 1))
            } else if length == 127 {
                let extended = try await read(8)
                length = extended.reduce(0) { $0 << 8 | Int($1) }
            }
            let mask = masked ? Array(try await read(4)) : [0, 0, 0, 0]
            let payload = Data(try await read(length).enumerated().map { $0.element ^ mask[$0.offset % 4] })
            return (fin, opcode, masked, payload)
        }

        /// 伺服器框架(不遮罩)。
        static func frame(opcode: UInt8, payload: Data, fin: Bool = true) -> Data {
            var frame = Data([(fin ? 0x80 : 0) | opcode])
            if payload.count < 126 {
                frame.append(UInt8(payload.count))
            } else if payload.count <= 0xFFFF {
                frame.append(126)
                frame.append(contentsOf: [UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)])
            } else {
                frame.append(127)
                frame.append(contentsOf: (0..<8).reversed().map { UInt8(truncatingIfNeeded: payload.count >> ($0 * 8)) })
            }
            return frame + payload
        }

        func send(opcode: UInt8, _ payload: Data, fin: Bool = true) {
            exec.sendStdout(Self.frame(opcode: opcode, payload: payload, fin: fin))
        }
    }

    private static func open(_ peer: Peer, token: String = "token-ok") async throws -> (any WebSocketSession, String) {
        let transport = SSHBridgeHostServiceTransport(execute: { command in
            #expect(command == HostServiceCommand.bridge)
            return peer.exec
        })
        async let opened = transport.open(bearerToken: token)
        let request = try await peer.acceptUpgrade()
        return (try await opened, request)
    }

    @Test("升級請求帶 Bearer 權杖、WebSocket 13 與 /v1/ws,不協商壓縮")
    func upgradeRequest() async throws {
        let peer = Peer()
        let (socket, request) = try await Self.open(peer, token: "abc123")
        await socket.close()

        #expect(request.hasPrefix("GET /v1/ws HTTP/1.1\r\n"))
        #expect(try Peer.header("Authorization", in: request) == "Bearer abc123")
        #expect(try Peer.header("Upgrade", in: request)?.lowercased() == "websocket")
        #expect(try Peer.header("Sec-WebSocket-Version", in: request) == "13")
        #expect(try Peer.header("Sec-WebSocket-Extensions", in: request) == nil)
    }

    @Test("Sec-WebSocket-Accept 不對：不是主機服務")
    func wrongAccept() async throws {
        let peer = Peer()
        let transport = SSHBridgeHostServiceTransport(execute: { _ in peer.exec })
        let opened = Task { try await transport.open(bearerToken: "token-ok") }
        _ = try await peer.acceptUpgrade(acceptOverride: "AAAA")

        await #expect(throws: HostServiceError.notHostService) { _ = try await opened.value }
        #expect(peer.exec.closed)
    }

    @Test("升級回應不是 101:不是主機服務")
    func notSwitchingProtocols() async throws {
        let peer = Peer()
        let transport = SSHBridgeHostServiceTransport(execute: { _ in peer.exec })
        let opened = Task { try await transport.open(bearerToken: "token-ok") }
        _ = try await peer.readRequestHead()
        peer.exec.sendStdout(Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8))

        await #expect(throws: HostServiceError.notHostService) { _ = try await opened.value }
    }

    @Test("送出的文字訊息是一個有遮罩的 text 框架")
    func sendsMaskedText() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)

        try await socket.send(#"{"type":"hello"}"#)
        let frame = try await peer.readFrame()
        await socket.close()

        #expect(frame.fin && frame.opcode == 0x1 && frame.masked)
        #expect(String(decoding: frame.payload, as: UTF8.self) == #"{"type":"hello"}"#)
    }

    @Test("長訊息用 16 位元與 64 位元長度，送與收都對")
    func extendedLengths() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)
        let medium = String(repeating: "中", count: 1_000)
        let large = String(repeating: "a", count: 70_000)

        try await socket.send(large)
        let sent = try await peer.readFrame()
        peer.send(opcode: 0x1, Data(medium.utf8))
        peer.send(opcode: 0x1, Data(large.utf8))
        let first = try await socket.receive()
        let second = try await socket.receive()
        await socket.close()

        #expect(sent.payload.count == 70_000)
        #expect(first == .text(medium))
        #expect(second == .text(large))
    }

    @Test("分段的訊息(continuation)組回一則；中間夾的 ping 立刻以相同內容回 pong")
    func fragmentsAndPing() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)

        peer.send(opcode: 0x1, Data(#"{"type":"#.utf8), fin: false)
        peer.send(opcode: 0x9, Data("beat".utf8))
        peer.send(opcode: 0x0, Data(#""welcome"}"#.utf8))
        let message = try await socket.receive()
        let pong = try await peer.readFrame()
        await socket.close()

        #expect(message == .text(#"{"type":"welcome"}"#))
        #expect(pong.opcode == 0xA && pong.masked && pong.payload == Data("beat".utf8))
    }

    @Test("標頭與第一個框架同一塊到達也讀得到")
    func frameInSameChunkAsHeaders() async throws {
        let peer = Peer()
        let transport = SSHBridgeHostServiceTransport(execute: { _ in peer.exec })
        async let opened = transport.open(bearerToken: "token-ok")
        let request = try await peer.readRequestHead()
        let key = try #require(try Peer.header("Sec-WebSocket-Key", in: request))
        peer.exec.sendStdout(
            Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(Peer.accept(for: key))\r\n\r\n".utf8)
                + Peer.frame(opcode: 0x1, payload: Data("early".utf8)))
        let socket = try await opened

        #expect(try await socket.receive() == .text("early"))
        await socket.close()
    }

    @Test("sendPing 等到 pong 才返回")
    func pingWaitsForPong() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)

        async let pinged: Void = socket.sendPing()
        let ping = try await peer.readFrame()
        peer.send(opcode: 0xA, ping.payload)
        try await pinged
        await socket.close()

        #expect(ping.opcode == 0x9 && ping.masked)
    }

    @Test("主機送 close(4401):收到 closed 與 close code,並回一個 close 框架")
    func closeFromHost() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)

        peer.send(opcode: 0x8, Data([0x11, 0x31]) + Data("device_token_revoked".utf8))
        let message = try await socket.receive()
        let reply = try await peer.readFrame()
        await socket.close()

        #expect(message == .closed(code: 4401))
        #expect(reply.opcode == 0x8 && reply.masked)
    }

    @Test("橋接程序在升級後結束(TCP 被主機服務關掉):收到 closed,之後的送出失敗")
    func bridgeExitsAfterUpgrade() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)

        peer.exec.exit(0)
        let message = try await socket.receive()

        #expect(message == .closed(code: nil))
        await #expect(throws: HostServiceError.connectionLost) { try await socket.send("x") }
        await socket.close()
    }

    @Test("等訊息的 receive 被取消就以 CancellationError 返回，之後到的訊息交給下一個 receive")
    func receiveHonorsCancellation() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)

        let waiting = Task { try await socket.receive() }
        let bridged = try #require(socket as? BridgedWebSocket)
        try await waitUntil { await bridged.waitingReceiverCount == 1 }
        waiting.cancel()
        let outcome = await waiting.result
        peer.send(opcode: 0x1, Data("after".utf8))
        let next = try await socket.receive()
        await socket.close()

        #expect(throws: CancellationError.self) { try outcome.get() }
        #expect(next == .text("after"))
    }

    @Test("已取消的 Task 呼叫 receive 立刻以 CancellationError 返回")
    func receiveWhenAlreadyCancelled() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)

        let waiting = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await socket.receive()
        }
        let outcome = await waiting.result
        await socket.close()

        #expect(throws: CancellationError.self) { try outcome.get() }
    }

    @Test("close 關掉 exec(橋接跟著結束)")
    func closeClosesExec() async throws {
        let peer = Peer()
        let (socket, _) = try await Self.open(peer)

        await socket.close()

        #expect(peer.exec.closed)
    }
}
