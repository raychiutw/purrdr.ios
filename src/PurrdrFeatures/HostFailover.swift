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
    /// 被跳過的組與原因(中繼裝置已滿或沒綁定、主機身分不符)。
    public var skipped: [ConnectionID: ConnectionFailoverEngine.SkipReason]
    /// 所有連線方式都不可用。
    public var noneAvailable: Bool
    /// 剛換路後建立新連線前要先等多久(全部連不上時越來越久)。
    public var switchDelay: Duration
    /// 從上次連上以來已經試過幾種連線方式(連不上時說明用)。
    public var triedCount: Int
}

/// 一台主機的備援引擎加上畫面要的附註(只在記憶體,不存檔、不同步)。
@MainActor
final class HostFailover {
    /// 設定的快照。結構(組的識別與種類、目前使用、中繼同意)改變才重建整個引擎;某一組的身分改變只重置那一組(K2)。
    struct Signature: Equatable {
        struct Path: Equatable {
            var id: ConnectionID
            var method: HostConfiguration.ConnectionMethod
            /// 這一組自己的身分(`HostConnectionEntry.identity`,涵蓋 HTTPS、SSH、中繼)。
            var identity: ConnectionIdentity?
        }

        var paths: [Path]
        var current: ConnectionID
        var allowsRelay: Bool

        init(_ host: HostConfiguration) {
            paths = host.connections.map { Path(id: $0.id, method: $0.connection.method, identity: $0.identity) }
            current = host.currentConnectionID
            allowsRelay = host.allowsRelayFailover
        }

        /// 引擎要不要整個重建:只看結構,不看身分。
        func needsRebuild(for new: Signature) -> Bool {
            guard paths.count == new.paths.count, current == new.current, allowsRelay == new.allowsRelay else { return true }
            return zip(paths, new.paths).contains { $0.id != $1.id || $0.method != $1.method }
        }

        /// 身分被換成別的值的組(第一次記下 nil → 有值不算):只重置這些組被身分擋下的狀態,別組的封鎖不動。
        func replacedIdentities(in new: Signature) -> [ConnectionID] {
            zip(paths, new.paths).filter { old, new in old.identity != nil && old.identity != new.identity }.map { old, _ in old.id }
        }
    }

    var signature: Signature
    var engine: ConnectionFailoverEngine
    /// 換路時加一:舊連線晚到的訊號用它辨識、丟掉。
    var generation = 0
    /// 最近一次換路是因為連不上(不是使用者指定)。
    var switchedAutomatically = false
    var noneAvailable = false

    init(host: HostConfiguration, startingAt: ConnectionID?, unpaired: Set<ConnectionID>, now: Date) {
        signature = Signature(host)
        engine = ConnectionFailoverEngine(
            paths: host.connections.map { .init(id: $0.id, isRelay: $0.connection.method == .relay) },
            enabled: true, allowsRelay: host.allowsRelayFailover, configuredCurrent: host.currentConnectionID, now: now,
            startingAt: startingAt, unpairedPaths: unpaired)
    }

    /// 使用者手動指定目前使用:同一組設定、從指定的那組開始的新引擎。
    func rebuiltEngine(
        for host: HostConfiguration, startingAt: ConnectionID, unpaired: Set<ConnectionID>
    ) -> ConnectionFailoverEngine {
        switchedAutomatically = false
        return ConnectionFailoverEngine(
            paths: host.connections.map { .init(id: $0.id, isRelay: $0.connection.method == .relay) },
            enabled: true, allowsRelay: host.allowsRelayFailover, configuredCurrent: host.currentConnectionID, now: Date(),
            startingAt: startingAt, unpairedPaths: unpaired)
    }

    var status: HostFailoverStatus {
        let preferred = engine.preferred ?? engine.active
        return HostFailoverStatus(
            activeID: engine.active, preferredID: preferred, isFailedOver: engine.isFailedOver && switchedAutomatically,
            isManualChoice: engine.active != preferred && !switchedAutomatically, skipped: engine.skipped,
            noneAvailable: noneAvailable, switchDelay: engine.switchDelay,
            triedCount: engine.triedSinceConnected)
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
            // 這組沒配對或權杖失效:換過去(或留在這)只會卡在要配對,所以當作這組不可用、跳下一組。
            case .notPaired, .deviceTokenInvalid, .deviceTokenRevoked: return .needsPairing
            case .devicePendingApproval, .pairingCodeInvalid, .pairingCodeExpired,
                .protocolVersionUnsupported, .hostServiceUpdateRequired, .herdrUnavailable, .herdrCapabilityMissing, .readOnlyDevice,
                .unsupported, .paneChanged, .queueFull, .queueItemUnknown, .agentArgumentNotAllowed, .bypassPermissionsDisabled:
                return nil
            default: return .connectFailed
            }
        case let error as RelayConnectionError:
            if error.isLimit { return .relayLimit(retryAfter: now.addingTimeInterval(error.retryDelay)) }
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
