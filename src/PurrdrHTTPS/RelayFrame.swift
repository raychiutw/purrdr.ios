import Foundation

/// 中繼傳輸模式的一個邏輯訊息(purrdr.host#ADR-0027、接回與序號補送見 purrdr.host#ADR-0029,#982):
/// 明文是 `[種類 1 byte][內容]`,再以 Noise 傳輸模式加密。
public enum RelayFrame: Equatable, Sendable {
    /// 主機服務協定的一則 JSON 文字訊息(沒有序號:舊版或接回協商之前)。
    case text(String)
    case ping
    case pong
    case close(code: UInt16, reason: String)
    /// 握手後第一個加密訊息:裝置權杖(等同 WebSocket 的 `Authorization: Bearer`)。
    case auth(String)
    /// 種類 6(app → 主機):接回請求,緊接在裝置權杖之後。
    case resumeRequest(RelayResumeRequest)
    /// 種類 7(主機 → app):接回回覆。
    case resumeReply(RelayResumeReply)
    /// 種類 8／9:有序號的文字訊息;每個方向各自一組序號,從 1 起。
    case sequencedText(seq: UInt64, text: String)
    /// 種類 10:累積 ack,我連續收到第幾號。
    case ack(UInt64)

    package enum Kind {
        static let textPart: UInt8 = 0
        static let textEnd: UInt8 = 1
        static let ping: UInt8 = 2
        static let pong: UInt8 = 3
        static let close: UInt8 = 4
        static let auth: UInt8 = 5
        static let resumeRequest: UInt8 = 6
        static let resumeReply: UInt8 = 7
        static let sequencedPart: UInt8 = 8
        static let sequencedEnd: UInt8 = 9
        static let ack: UInt8 = 10
    }
}

/// 種類 6 的內容:`{"v":1,"session_id":"<32 位小寫 hex>","last_received_seq":N}`(第一次連線 N 為 0)。
public struct RelayResumeRequest: Equatable, Sendable {
    public static let version = 1
    public var sessionID: String
    public var lastReceivedSeq: UInt64

    public init(sessionID: String, lastReceivedSeq: UInt64) {
        self.sessionID = sessionID
        self.lastReceivedSeq = lastReceivedSeq
    }

    /// 欄位順序固定(`v`、`session_id`、`last_received_seq`),位元組與測試向量一致。
    var json: Data {
        Data(#"{"v":\#(Self.version),"session_id":\#(RelayJSON.quoted(sessionID)),"last_received_seq":\#(lastReceivedSeq)}"#.utf8)
    }
}

/// 種類 7 的內容:`{"v":1,"resumed":true|false,"last_received_seq":M}`;不認得的 `v` 或其他拒絕以 `error.code` 回。
public enum RelayResumeReply: Equatable, Sendable {
    /// `resumed` 為 true 時雙方從對方回報的最後序號之後補送;false 是全新的 session(不補送,要重新同步)。
    case accepted(resumed: Bool, lastReceivedSeq: UInt64)
    case rejected(code: String)
}

public enum RelayChannelError: Error, Equatable, Sendable {
    /// 解密失敗或格式不對:通道不能再用,要關閉連線重連。
    case corrupted
    case messageTooLarge
    /// 接回請求的 `v` 不是 1。
    case unsupportedResumeVersion
}

/// 明文框的編碼與解碼(沒有 Noise):加解密之外的框格式都在這裡,可以直接對拍測試向量。
/// 解碼端自己收文字分段:同一則訊息的分段必須同種類(沒序號或有序號)、有序號的必須同一個序號,否則當格式錯誤。
package struct RelayFrameCodec: Sendable {
    /// 一則 Noise 訊息最多 65535 bytes,扣掉 16 bytes 認證標籤與 1 byte 種類。
    package static let maximumFragment = 65535 - 16 - 1
    /// 有序號的分段再扣掉 8 bytes 序號。
    package static let maximumSequencedFragment = maximumFragment - 8
    /// 重組後單則文字的上限(與 WebSocket 一致,64 MiB)。
    package static let maximumMessage = 64 << 20

    private enum Partial: Equatable {
        case none
        case plain
        case sequenced(UInt64)
    }

    private var partial = Data()
    private var partialKind = Partial.none

    package init() {}

    /// 把一個訊息編成一到多個明文框。
    package static func encode(_ frame: RelayFrame) throws -> [Data] {
        switch frame {
        case .text(let text):
            let chunks = try fragments(of: text, size: maximumFragment)
            return chunks.enumerated().map { index, chunk in
                Data([index == chunks.count - 1 ? RelayFrame.Kind.textEnd : RelayFrame.Kind.textPart]) + chunk
            }
        case .sequencedText(let seq, let text):
            let prefix = bigEndian(seq)
            let chunks = try fragments(of: text, size: maximumSequencedFragment)
            return chunks.enumerated().map { index, chunk in
                Data([index == chunks.count - 1 ? RelayFrame.Kind.sequencedEnd : RelayFrame.Kind.sequencedPart]) + prefix + chunk
            }
        case .ping: return [Data([RelayFrame.Kind.ping])]
        case .pong: return [Data([RelayFrame.Kind.pong])]
        case .close(let code, let reason):
            let code = withUnsafeBytes(of: code.bigEndian) { Data($0) }
            // 原因最多 123 bytes,不切斷字元。
            var text = reason
            while text.utf8.count > 123 { text.removeLast() }
            return [Data([RelayFrame.Kind.close]) + code + Data(text.utf8)]
        case .auth(let token):
            return [Data([RelayFrame.Kind.auth]) + Data(token.utf8)]
        case .resumeRequest(let request):
            return [Data([RelayFrame.Kind.resumeRequest]) + request.json]
        case .resumeReply(let reply):
            return [Data([RelayFrame.Kind.resumeReply]) + replyJSON(reply)]
        case .ack(let seq):
            return [Data([RelayFrame.Kind.ack]) + bigEndian(seq)]
        }
    }

    /// 解一個明文框;文字訊息還沒收完最後一段時回 `nil`。
    package mutating func decode(_ plaintext: Data) throws -> RelayFrame? {
        guard let kind = plaintext.first else { throw RelayChannelError.corrupted }
        let content = Data(plaintext.dropFirst())
        switch kind {
        case RelayFrame.Kind.textPart, RelayFrame.Kind.textEnd:
            guard partialKind == .none || partialKind == .plain else { throw rejectPartial() }
            partialKind = .plain
            return try collect(content, isLast: kind == RelayFrame.Kind.textEnd) { .text($0) }
        case RelayFrame.Kind.sequencedPart, RelayFrame.Kind.sequencedEnd:
            guard content.count >= 8 else { throw rejectPartial() }
            let seq = Self.readSequence(content)
            // 序號從 1 起;0 不是合法的訊息序號。
            guard seq >= 1 else { throw rejectPartial() }
            guard partialKind == .none || partialKind == .sequenced(seq) else { throw rejectPartial() }
            partialKind = .sequenced(seq)
            return try collect(Data(content.dropFirst(8)), isLast: kind == RelayFrame.Kind.sequencedEnd) {
                .sequencedText(seq: seq, text: $0)
            }
        case RelayFrame.Kind.ping: return .ping
        case RelayFrame.Kind.pong: return .pong
        case RelayFrame.Kind.auth: return .auth(String(decoding: content, as: UTF8.self))
        case RelayFrame.Kind.close:
            guard content.count >= 2 else { throw RelayChannelError.corrupted }
            let code = UInt16(content[content.startIndex]) << 8 | UInt16(content[content.startIndex + 1])
            return .close(code: code, reason: String(decoding: content.dropFirst(2), as: UTF8.self))
        case RelayFrame.Kind.resumeRequest: return .resumeRequest(try Self.decodeRequest(content))
        case RelayFrame.Kind.resumeReply: return .resumeReply(try Self.decodeReply(content))
        case RelayFrame.Kind.ack:
            guard content.count == 8 else { throw RelayChannelError.corrupted }
            return .ack(Self.readSequence(content))
        default: throw RelayChannelError.corrupted
        }
    }

    // MARK: - 分段

    private static func fragments(of text: String, size: Int) throws -> [Data] {
        let bytes = Data(text.utf8)
        guard bytes.count <= maximumMessage else { throw RelayChannelError.messageTooLarge }
        var chunks: [Data] = stride(from: 0, to: bytes.count, by: size).map { bytes.subdata(in: $0..<min($0 + size, bytes.count)) }
        if chunks.isEmpty { chunks = [Data()] }
        return chunks
    }

    private mutating func rejectPartial() -> RelayChannelError {
        partial = Data()
        partialKind = .none
        return .corrupted
    }

    private mutating func collect(_ content: Data, isLast: Bool, make: (String) -> RelayFrame) throws -> RelayFrame? {
        guard partial.count + content.count <= Self.maximumMessage else { throw RelayChannelError.messageTooLarge }
        partial += content
        if !isLast { return nil }
        defer {
            partial = Data()
            partialKind = .none
        }
        guard let text = String(data: partial, encoding: .utf8) else { throw RelayChannelError.corrupted }
        return make(text)
    }

    // MARK: - 序號與 JSON

    private static func bigEndian(_ value: UInt64) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }

    private static func readSequence(_ content: Data) -> UInt64 {
        content.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    private static func isSessionID(_ text: String) -> Bool {
        text.utf8.count == 32 && text.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// 接回請求的線上格式;JSONDecoder 嚴格比對型別(true 不是整數、1 不是布林、小數不是整數、負數不是 UInt64)。
    private struct RequestWire: Decodable {
        var v: Int
        var session_id: String?
        var last_received_seq: UInt64?
    }

    private struct ReplyWire: Decodable {
        struct ErrorBody: Decodable { var code: String? }
        var v: Int
        var error: ErrorBody?
        var resumed: Bool?
        var last_received_seq: UInt64?
    }

    private static func decodeRequest(_ content: Data) throws -> RelayResumeRequest {
        guard let wire = try? JSONDecoder().decode(RequestWire.self, from: content) else { throw RelayChannelError.corrupted }
        guard wire.v == RelayResumeRequest.version else { throw RelayChannelError.unsupportedResumeVersion }
        guard let sessionID = wire.session_id, isSessionID(sessionID), let last = wire.last_received_seq else {
            throw RelayChannelError.corrupted
        }
        return RelayResumeRequest(sessionID: sessionID, lastReceivedSeq: last)
    }

    private static func decodeReply(_ content: Data) throws -> RelayResumeReply {
        guard let wire = try? JSONDecoder().decode(ReplyWire.self, from: content) else { throw RelayChannelError.corrupted }
        if let error = wire.error {
            return .rejected(code: error.code ?? "relay_resume_failed")
        }
        guard wire.v == RelayResumeRequest.version else { return .rejected(code: "relay_unsupported_version") }
        guard let resumed = wire.resumed, let last = wire.last_received_seq else { throw RelayChannelError.corrupted }
        return .accepted(resumed: resumed, lastReceivedSeq: last)
    }

    private static func replyJSON(_ reply: RelayResumeReply) -> Data {
        switch reply {
        case .accepted(let resumed, let last):
            Data(#"{"v":1,"resumed":\#(resumed),"last_received_seq":\#(last)}"#.utf8)
        case .rejected(let code):
            Data(#"{"v":1,"error":{"code":\#(RelayJSON.quoted(code)),"message":\#(RelayJSON.quoted(code))}}"#.utf8)
        }
    }
}

/// 組 JSON 字串字面值用的最小轉義(引號、反斜線、控制字元)。
enum RelayJSON {
    static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 {
                    result += "\\u" + String(format: "%04x", scalar.value)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}

/// 一條完成握手的加密通道要提供的東西:把訊息加密成密文、解開收到的密文。
/// 只有 `RelaySecureChannel`(Noise)正式使用;測試以不加密的替身驗證序號與補送的邏輯。
package protocol RelayFrameChannel: Sendable {
    mutating func seal(_ frame: RelayFrame) throws -> [Data]
    /// 解一則密文;文字訊息還沒收完最後一段時回 `nil`。
    mutating func open(_ ciphertext: Data) throws -> RelayFrame?
}

/// 完成握手的加密通道。每個方向各自的計數器在 Noise 裡:訊息順序錯亂或遺失就解不開。
public struct RelaySecureChannel: RelayFrameChannel, Sendable {
    private var transport: NoiseTransport
    private var codec = RelayFrameCodec()

    package init(transport: NoiseTransport) { self.transport = transport }

    public var handshakeHash: Data { transport.handshakeHash }

    /// 把一個訊息加密成一到多則密文(文字超過一段就切段)。
    public mutating func seal(_ frame: RelayFrame) throws -> [Data] {
        try RelayFrameCodec.encode(frame).map { try transport.encrypt($0) }
    }

    /// 把一則已經組好的明文(`[種類 1 byte][內容]`)直接加密;給還沒有 `RelayFrame` 對應的種類用(純中繼配對的種類 11、12,#1044)。
    package mutating func sealPlaintext(_ plaintext: Data) throws -> Data {
        try transport.encrypt(plaintext)
    }

    /// 解一則密文成明文,不經框格式解碼(同上)。
    package mutating func openPlaintext(_ ciphertext: Data) throws -> Data {
        do { return try transport.decrypt(ciphertext) } catch { throw RelayChannelError.corrupted }
    }

    /// 解一則密文;文字訊息還沒收完最後一段時回 `nil`。
    public mutating func open(_ ciphertext: Data) throws -> RelayFrame? {
        // Noise 一則訊息最多 65535 bytes:更長的不是合法密文,不用先解密。
        guard ciphertext.count <= 65535 else { throw RelayChannelError.corrupted }
        let plaintext: Data
        do { plaintext = try transport.decrypt(ciphertext) } catch { throw RelayChannelError.corrupted }
        return try codec.decode(plaintext)
    }
}
