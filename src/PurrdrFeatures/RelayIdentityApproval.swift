import PurrdrCore
import PurrdrHTTPS

/// 配對這一次「預期的主機身分」:握手與存檔都只問它,任何其他公鑰一律擋下。
public enum ExpectedHostIdentity: Sendable, Equatable {
    /// 這一組原本釘住的身分(`ConnectionIdentity` 比較,不分大小寫)。
    case pinned(ConnectionIdentity)
    /// 使用者確認接受的那把新公鑰。掃描當下只知道 QR 上的指紋(握手時由配對連線驗證公鑰一定是它),所以以指紋表示。
    case acceptedFingerprint(String)

    /// 這把公鑰(十六進位)是不是預期的那一把。
    public func admits(publicKeyHex: String) -> Bool {
        switch self {
        case .pinned(let identity):
            return identity == .relayPublicKey(publicKeyHex)
        case .acceptedFingerprint(let fingerprint):
            guard let key = HostIdentityVerifier.bytes(hex: publicKeyHex) else { return false }
            return RelayPairingInvitation.fingerprint(ofHostPublicKey: key) == fingerprint.lowercased()
        }
    }
}

/// 重新配對時使用者對主機身分的決定。使用者確認的是「接受這一把公鑰」,不是一個開關:
/// 這個值只存在於一次配對嘗試(暫存的那份邀請)裡,換邀請、重設、取消、任何重新開始的入口都從 `.mustMatch` 重來,不會沿用上次的確認。
public enum IdentityApproval: Sendable, Equatable {
    /// 還沒有任何確認:只接受這一組原本釘住的身分。
    case mustMatch(ConnectionIdentity)
    /// 掃到的主機指紋與釘住的不同:等使用者決定,確認前不連線。
    case awaitingConfirmation(old: ConnectionIdentity, newFingerprint: String)
    /// 使用者確認「是同一台」:只接受指紋是它的那一把公鑰。
    case accepted(old: ConnectionIdentity, fingerprint: String)

    /// 握手與存檔要比對的身分;等待確認時沒有(不會連線)。
    public var expected: ExpectedHostIdentity? {
        switch self {
        case .mustMatch(let old): .pinned(old)
        case .awaitingConfirmation: nil
        case .accepted(_, let fingerprint): .acceptedFingerprint(fingerprint)
        }
    }
}
