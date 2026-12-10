import Foundation
import PurrdrCore

/// 一台主機的自動備援狀態,給畫面看(#1271、ADR-0033)。
public struct HostFailoverStatus: Equatable, Sendable {
    /// 現在實際在用的那一組。
    public var activeID: ConnectionID
    /// 優先序第一個可用的那一組(「切回」要回去的)。
    public var preferredID: ConnectionID
    /// 因為前面的連線方式連不上而改用後面那組(GLOSSARY「備援中」);使用者自己指定的不算。
    public var isFailedOver: Bool
    /// 使用者自己指定了非第一組(「已改用 X」,不是備援)。
    public var isManualChoice: Bool
    /// 被跳過的組與原因(中繼額度用完或裝置已滿、主機身分不符)。
    public var skipped: [ConnectionID: ConnectionFailoverEngine.SkipReason]
    /// 還沒有記下主機身分、無從比對,所以暫時不換路。
    public var waitsForIdentity: Bool
    /// 所有連線方式都不可用。
    public var noneAvailable: Bool
}

/// 一台主機的備援引擎加上畫面要的附註(只在記憶體,不存檔、不同步)。
@MainActor
final class HostFailover {
    struct Signature: Equatable {
        struct Path: Equatable {
            var id: ConnectionID
            var method: HostConfiguration.ConnectionMethod
        }

        var paths: [Path]
        var current: ConnectionID
        var allowsRelay: Bool

        init(_ host: HostConfiguration) {
            paths = host.connections.map { Path(id: $0.id, method: $0.connection.method) }
            current = host.currentConnectionID
            allowsRelay = host.allowsRelayFailover
        }
    }

    let signature: Signature
    var engine: ConnectionFailoverEngine
    /// 換路時加一:舊連線晚到的訊號用它辨識、丟掉。
    var generation = 0
    /// 最近一次換路是因為連不上(不是使用者指定)。
    var switchedAutomatically = false
    var waitsForIdentity = false
    var noneAvailable = false

    init(host: HostConfiguration, startingAt: ConnectionID?, now: Date) {
        signature = Signature(host)
        engine = ConnectionFailoverEngine(
            paths: host.connections.map { .init(id: $0.id, isRelay: $0.connection.method == .relay) },
            enabled: true, allowsRelay: host.allowsRelayFailover, configuredCurrent: host.currentConnectionID, now: now,
            startingAt: startingAt)
        switchedAutomatically = false
    }

    var status: HostFailoverStatus {
        let preferred = engine.preferred ?? engine.active
        return HostFailoverStatus(
            activeID: engine.active, preferredID: preferred, isFailedOver: engine.isFailedOver && switchedAutomatically,
            isManualChoice: engine.active != preferred && !switchedAutomatically, skipped: engine.skipped,
            waitsForIdentity: waitsForIdentity, noneAvailable: noneAvailable)
    }
}

/// 連線錯誤 → 備援引擎看得懂的失敗。回 `nil` 表示這個錯誤跟「這組連不上」無關(要使用者處理、或是連上之後的操作失敗),不計次。
enum FailoverClassifier {
    static func failure(of error: any Error, now: Date) -> ConnectionFailoverEngine.Failure? {
        if error is CancellationError { return nil }
        switch error {
        case let error as HostServiceError:
            switch error {
            // 主機身分和已記下的不一樣:可能不是同一台主機,擋下這組(中繼的 Noise 公鑰不符則握手直接失敗、連不上)。
            case .hostIdentityChanged, .hostIdentityMissing, .hostIdentityInvalid: return .identityMismatch
            case .notPaired, .deviceTokenInvalid, .deviceTokenRevoked, .devicePendingApproval, .pairingCodeInvalid, .pairingCodeExpired,
                .protocolVersionUnsupported, .hostServiceUpdateRequired, .herdrUnavailable, .herdrCapabilityMissing, .readOnlyDevice,
                .unsupported, .paneChanged, .queueFull, .queueItemUnknown, .agentArgumentNotAllowed, .bypassPermissionsDisabled:
                return nil
            default: return .connectFailed
            }
        case let error as RelayConnectionError:
            if error.isLimit { return .relayLimit(retryAfter: now.addingTimeInterval(error.retryDelay(now: now))) }
            return error.requiresAppUpdate ? nil : .connectFailed
        case let error as SSHConnectionError:
            switch error {
            case .hostKeyChanged: return .identityMismatch
            case .hostKeyUnverified, .tailscaleCheckCancelled: return nil
            default: return .connectFailed
            }
        case is HerdrError:
            return nil
        default:
            return .connectFailed
        }
    }
}
