import Foundation

// 純中繼配對的握手(#1044、purrdr.host ADR-0027／ADR-0030):app 只有 QR 的主機公鑰指紋,
// Noise NKpsk0 的遠端靜態公鑰取自主機明文回覆的 `host_public_key`(64 位小寫 hex);
// 先驗 SHA-256(公鑰) 等於 QR 的指紋才往下做,不符或欄位缺少就中止,**不產生也不送 Noise 第一則**。

extension RelayHandshake {
    /// 收到主機的明文回覆:核對 `host_public_key` 與 QR 的指紋,再做一般的 `receive`,回 Noise 第一則。
    /// 主機的明文錯誤碼(沒有共同 suite 等)照一般握手處理。
    public mutating func receive(reply: String, expectedHostFingerprint: String) throws -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else {
            throw RelayHandshakeError.invalidReply
        }
        // 主機的明文錯誤:交給一般的 receive 對應成錯誤(公鑰用不到)。
        if object["error"] != nil {
            return try receive(reply: reply, hostPublicKey: Data(repeating: 0, count: 32))
        }
        guard let text = object["host_public_key"] as? String else { throw RelayPairingError.hostPublicKeyMissing }
        guard let key = Self.lowercaseHex32(text) else { throw RelayPairingError.hostPublicKeyInvalid }
        guard RelayPairingInvitation.fingerprint(ofHostPublicKey: key) == expectedHostFingerprint.lowercased() else {
            throw RelayPairingError.hostFingerprintMismatch
        }
        return try receive(reply: reply, hostPublicKey: key)
    }

    /// 明文回覆裡的 `host_public_key`(64 位小寫 hex)的原始位元組;沒有或格式不對回 `nil`。
    static func hostPublicKey(inReply reply: String) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any],
              let text = object["host_public_key"] as? String
        else { return nil }
        return lowercaseHex32(text)
    }

    private static func lowercaseHex32(_ text: String) -> Data? {
        guard text.utf8.count == 64, text.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else { return nil }
        var data = Data()
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}
