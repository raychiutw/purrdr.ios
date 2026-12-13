import Foundation
import Observation
import PurrdrCore
import PurrdrHTTPS

/// 既有主機改用中繼(purrdr.ios#1331、purrdr.host#329、purrdr.host#ADR-0032):引導與新增主機相同(選中繼服務 → 設定碼 →
/// 主機上 `purrdr relay set`),但**不透過既有連線安裝任何東西**。使用者說主機設好後:
/// - 主機連得上且宣告 `relay_access`:`relay.access` 讀房間資訊與新的 app 金鑰,加一組中繼連線並切過去,不必重新核准。
/// - 不支援或連不上:改掃主機 `purrdr pair --wait` 顯示的 QR 重新配對(`RelaySetupModel` 的掃描步驟)。
///
/// 設定碼的選取、顯示與掃描狀態都在 `setup`;這裡只管「確認之後」。
@MainActor
@Observable
public final class RelaySwitchModel {
    public enum Phase: Equatable, Sendable {
        /// 還在選中繼服務、顯示設定碼。
        case preparing
        /// 讀主機的中繼資訊中。
        case checking
        /// 已切換到中繼。
        case switched
        /// 這次沒成功但可以再試(設定碼保留)。
        case retry(Reason)
        /// 主機連不上或不支援:改掃 QR 重新配對。
        case needsPairing
        /// 存不進去:什麼都沒切換。
        case saveFailed
    }

    public enum Reason: Equatable, Sendable {
        /// 主機還沒設定中繼(還沒執行 `purrdr relay set`)。
        case hostNotSet
        /// 主機設的是別的房間(貼了別的設定碼)。
        case otherRoom
    }

    /// 讀這台主機的中繼資訊(正式是 `HostServiceRelayStatusReader.access()`,走現有的 HTTPS／SSH 連線);連不上或不支援就丟錯。
    public typealias ReadAccess = @MainActor () async throws -> RelayAccessReading
    /// 把加了中繼連線的主機存下、搬裝置權杖、存 app 金鑰並切過去;失敗要自己清掉半套結果。
    public typealias Apply = @MainActor (_ host: HostConfiguration, _ connection: ConnectionID, _ appKey: String) throws -> Void

    /// 連不上或不支援時,使用者在主機終端機執行的指令(顯示配對 QR 並等核准)。
    public static let pairCommand = "purrdr pair --wait"

    public private(set) var phase: Phase = .preparing
    public let host: HostConfiguration
    public let setup: RelaySetupModel

    @ObservationIgnored private let readAccess: ReadAccess
    @ObservationIgnored private let apply: Apply

    public init(host: HostConfiguration, setup: RelaySetupModel, readAccess: @escaping ReadAccess, apply: @escaping Apply) {
        self.host = host
        self.setup = setup
        self.readAccess = readAccess
        self.apply = apply
        if setup.hostName.isEmpty { setup.hostName = host.name }
    }

    /// 目前連線是中繼的主機不能用:`relay.access` 換新金鑰後,正在用舊金鑰的中繼連線會被關閉。
    public static func canSwitch(_ host: HostConfiguration) -> Bool { host.connection.method != .relay }

    /// 使用者說已在主機上貼好設定碼。
    public func confirmHostSet() async {
        guard phase != .checking, let roomID = setup.setupCode?.roomID else { return }
        phase = .checking
        let reading: RelayAccessReading
        do {
            reading = try await readAccess()
        } catch is CancellationError {
            phase = .preparing
            return
        } catch {
            fallBackToPairing()
            return
        }
        switch reading {
        case .notConfigured:
            phase = .retry(.hostNotSet)
        case .granted(let grant):
            guard grant.roomID == roomID else {
                refreshExistingRelayEntry(with: grant)
                phase = .retry(.otherRoom)
                return
            }
            switchToRelay(grant)
        }
    }

    /// 離開引導:設定碼丟掉、配對中斷。
    public func finish() { setup.finish() }

    private func switchToRelay(_ grant: RelayAccessGrant) {
        guard let address = RelayAddress(keyHash: grant.roomID, hostPublicKey: grant.hostPublicKey, relayURL: grant.relayURL) else {
            fallBackToPairing()
            return
        }
        // 已有中繼那組就換掉它的位址(識別與權杖鍵不變),沒有才加一組;原本的連線都保留。
        let updated: HostConfiguration
        let connectionID: ConnectionID
        if let existing = host.connections.first(where: { $0.connection.method == .relay }) {
            connectionID = existing.id
            updated = host.replacingConnection(existing.id, with: .relay(address)).selectingConnection(existing.id)
        } else {
            connectionID = ConnectionID(UUID())
            updated = host.addingConnection(.relay(address), id: connectionID).selectingConnection(connectionID)
        }
        do {
            try apply(updated, connectionID, grant.appKey)
            setup.finish()
            phase = .switched
        } catch {
            setup.finish()
            phase = .saveFailed
        }
    }

    /// 讀取 `relay.access` 時主機已換掉這台裝置的 app 金鑰:手機上已有這台主機的中繼連線就用新值更新它(不切換),不然舊金鑰連不上。
    private func refreshExistingRelayEntry(with grant: RelayAccessGrant) {
        guard let existing = host.connections.first(where: { $0.connection.method == .relay }),
              let address = RelayAddress(keyHash: grant.roomID, hostPublicKey: grant.hostPublicKey, relayURL: grant.relayURL)
        else { return }
        try? apply(host.replacingConnection(existing.id, with: .relay(address)), existing.id, grant.appKey)
    }

    private func fallBackToPairing() {
        setup.beginScanning()
        phase = .needsPairing
    }
}

extension RelaySwitchModel: Identifiable {
    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}
