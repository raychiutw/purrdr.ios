import Foundation

/// 中繼傳輸模式的一個邏輯訊息(ADR-0027):明文是 `[種類 1 byte][內容]`,再以 Noise 傳輸模式加密。
/// 接回與序號的種類(6～10,#982、purrdr.host ADR-0029)留給後續票:現在收到就當格式錯誤。
public enum RelayFrame: Equatable, Sendable {
    /// 主機服務協定的一則 JSON 文字訊息。
    case text(String)
    case ping
    case pong
    case close(code: UInt16, reason: String)
    /// 握手後第一個加密訊息:裝置權杖(等同 WebSocket 的 `Authorization: Bearer`)。
    case auth(String)

    package enum Kind {
        static let textPart: UInt8 = 0
        static let textEnd: UInt8 = 1
        static let ping: UInt8 = 2
        static let pong: UInt8 = 3
        static let close: UInt8 = 4
        static let auth: UInt8 = 5
    }
}

public enum RelayChannelError: Error, Equatable, Sendable {
    /// 解密失敗或格式不對:通道不能再用,要關閉連線重連。
    case corrupted
    case messageTooLarge
}

/// 完成握手的加密通道。每個方向各自的計數器在 Noise 裡:訊息順序錯亂或遺失就解不開。
public struct RelaySecureChannel: Sendable {
    /// 一則 Noise 訊息最多 65535 bytes,扣掉 16 bytes 認證標籤與 1 byte 種類。
    static let maximumFragment = 65535 - 16 - 1
    /// 重組後單則文字的上限(與 WebSocket 一致,64 MiB)。
    static let maximumMessage = 64 << 20
    private var transport: NoiseTransport
    private var partial = Data()

    package init(transport: NoiseTransport) { self.transport = transport }

    public var handshakeHash: Data { transport.handshakeHash }

    private mutating func sealOne(_ kind: UInt8, _ content: Data) throws -> Data {
        try transport.encrypt(Data([kind]) + content)
    }

    /// 把一個訊息加密成一到多則密文(文字超過一段就切段)。
    public mutating func seal(_ frame: RelayFrame) throws -> [Data] {
        switch frame {
        case .text(let text):
            let bytes = Data(text.utf8)
            guard bytes.count <= Self.maximumMessage else { throw RelayChannelError.messageTooLarge }
            var chunks: [Data] = stride(from: 0, to: bytes.count, by: Self.maximumFragment).map {
                bytes.subdata(in: $0..<min($0 + Self.maximumFragment, bytes.count))
            }
            if chunks.isEmpty { chunks = [Data()] }
            return try chunks.enumerated().map { index, chunk in
                try sealOne(index == chunks.count - 1 ? RelayFrame.Kind.textEnd : RelayFrame.Kind.textPart, chunk)
            }
        case .ping: return [try sealOne(RelayFrame.Kind.ping, Data())]
        case .pong: return [try sealOne(RelayFrame.Kind.pong, Data())]
        case .close(let code, let reason):
            let code = withUnsafeBytes(of: code.bigEndian) { Data($0) }
            // 原因最多 123 bytes,不切斷字元。
            var text = reason
            while text.utf8.count > 123 { text.removeLast() }
            return [try sealOne(RelayFrame.Kind.close, code + Data(text.utf8))]
        case .auth(let token):
            return [try sealOne(RelayFrame.Kind.auth, Data(token.utf8))]
        }
    }

    /// 解一則密文;文字訊息還沒收完最後一段時回 `nil`。
    public mutating func open(_ ciphertext: Data) throws -> RelayFrame? {
        let plaintext: Data
        do { plaintext = try transport.decrypt(ciphertext) } catch { throw RelayChannelError.corrupted }
        guard let kind = plaintext.first else { throw RelayChannelError.corrupted }
        let content = plaintext.dropFirst()
        switch kind {
        case RelayFrame.Kind.textPart, RelayFrame.Kind.textEnd:
            guard partial.count + content.count <= Self.maximumMessage else { throw RelayChannelError.messageTooLarge }
            partial += content
            if kind == RelayFrame.Kind.textPart { return nil }
            defer { partial = Data() }
            guard let text = String(data: partial, encoding: .utf8) else { throw RelayChannelError.corrupted }
            return .text(text)
        case RelayFrame.Kind.ping: return .ping
        case RelayFrame.Kind.pong: return .pong
        case RelayFrame.Kind.auth: return .auth(String(decoding: content, as: UTF8.self))
        case RelayFrame.Kind.close:
            guard content.count >= 2 else { throw RelayChannelError.corrupted }
            let code = UInt16(content[content.startIndex]) << 8 | UInt16(content[content.startIndex + 1])
            return .close(code: code, reason: String(decoding: content.dropFirst(2), as: UTF8.self))
        default: throw RelayChannelError.corrupted
        }
    }
}
