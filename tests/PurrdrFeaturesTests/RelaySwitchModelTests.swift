import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

@testable import PurrdrFeatures

/// 既有主機改用中繼(purrdr.ios#1331、purrdr.host#329、ADR-0032):設定碼 → 主機 `purrdr relay set` →
/// 連得上就 `relay.access` 直接切換,連不上或不支援就引導掃 QR 重新配對。
@MainActor
@Suite("改用中繼:model")
struct RelaySwitchModelTests {
    static let accountID = RelaySetupModelTests.accountID
    static let appKey = String(repeating: "5c", count: 32)
    static let hostPublicKey = String(repeating: "ab", count: 32)
    static let relayURL = "https://purrdr-relay.mysub.workers.dev"

    final class Applied {
        var calls: [(host: HostConfiguration, connection: ConnectionID, appKey: String)] = []
        var failure: (any Error)?
    }

    struct Parts {
        var model: RelaySwitchModel
        var setup: RelaySetupModel
        var pairing: FakeRelayPairing
        var applied: Applied
        var reads: ReadCounter
    }

    final class ReadCounter {
        var count = 0
        var reading: Result<RelayAccessReading, any Error> = .success(.notConfigured)
    }

    static func existingHost(_ connection: HostConfiguration.Connection? = nil) -> HostConfiguration {
        HostConfiguration(name: "書房主機", connection: connection ?? .https(HostServiceAddress("study.tail1234.ts.net")!))
    }

    static func makeParts(host: HostConfiguration = existingHost()) -> Parts {
        let base = RelaySetupModelTests.makeParts()
        let applied = Applied()
        let reads = ReadCounter()
        let model = RelaySwitchModel(
            host: host, setup: base.setup,
            readAccess: {
                reads.count += 1
                return try reads.reading.get()
            },
            apply: { updated, connection, appKey in
                if let failure = applied.failure { throw failure }
                applied.calls.append((updated, connection, appKey))
            })
        return Parts(model: model, setup: base.setup, pairing: base.pairing, applied: applied, reads: reads)
    }

    static func grant(roomID: String, relayURL: String = relayURL) -> RelayAccessReading {
        .granted(RelayAccessGrant(relayURL: relayURL, roomID: roomID, appKey: appKey, hostPublicKey: hostPublicKey))
    }

    static func codeRoom(_ parts: Parts) throws -> String {
        parts.setup.select(accountID: accountID)
        return try #require(parts.setup.setupCode).roomID
    }

    @Test("名稱預設用主機原本的名稱;使用者沒另外填")
    func keepsTheHostName() {
        let parts = Self.makeParts()

        #expect(parts.setup.hostName == "書房主機")
    }

    @Test("連得上、主機宣告 relay_access:讀到房間資訊後加一組中繼連線並切過去,不重新核准、不掃 QR")
    func switchesWithoutPairing() async throws {
        let parts = Self.makeParts()
        let roomID = try Self.codeRoom(parts)
        parts.reads.reading = .success(Self.grant(roomID: roomID))

        await parts.model.confirmHostSet()

        #expect(parts.model.phase == .switched)
        #expect(parts.reads.count == 1)
        let call = try #require(parts.applied.calls.first)
        #expect(call.appKey == Self.appKey)
        #expect(call.host.id == parts.model.host.id)
        #expect(call.host.connections.count == 2)
        #expect(call.host.currentConnectionID == call.connection)
        guard case .relay(let address) = call.host.connection else {
            Issue.record("目前使用的不是中繼連線")
            return
        }
        #expect(address.keyHash == roomID)
        #expect(address.hostPublicKey == Self.hostPublicKey)
        #expect(address.relayURL == Self.relayURL)
        // 原本的連線保留在清單裡
        #expect(call.host.connections.first?.connection.method == .https)
        #expect(parts.setup.setupCode == nil)
        #expect(parts.setup.step != .scanning)
    }

    @Test("主機已有中繼連線:換掉那一組的位址、沿用它的識別,不多加一組")
    func replacesAnExistingRelayEntry() async throws {
        var host = Self.existingHost()
        let oldAddress = try #require(RelayAddress(keyHash: String(repeating: "11", count: 32), hostPublicKey: Self.hostPublicKey, relayURL: Self.relayURL))
        host = host.addingConnection(.relay(oldAddress))
        let relayEntryID = try #require(host.connections.last?.id)
        let parts = Self.makeParts(host: host)
        let roomID = try Self.codeRoom(parts)
        parts.reads.reading = .success(Self.grant(roomID: roomID))

        await parts.model.confirmHostSet()

        let call = try #require(parts.applied.calls.first)
        #expect(call.host.connections.count == 2)
        #expect(call.connection == relayEntryID)
        #expect(call.host.relay?.keyHash == roomID)
    }

    @Test("主機還沒設定中繼:提示去主機執行指令,設定碼保留可以再試")
    func hostNotSetYet() async throws {
        let parts = Self.makeParts()
        _ = try Self.codeRoom(parts)
        parts.reads.reading = .success(.notConfigured)

        await parts.model.confirmHostSet()

        #expect(parts.model.phase == .retry(.hostNotSet))
        #expect(parts.setup.setupCode != nil)
        #expect(parts.applied.calls.isEmpty)
    }

    @Test("主機設的是別的房間(貼了別的設定碼):不存、不切換,設定碼保留")
    func otherRoom() async throws {
        let parts = Self.makeParts()
        _ = try Self.codeRoom(parts)
        parts.reads.reading = .success(Self.grant(roomID: String(repeating: "99", count: 32)))

        await parts.model.confirmHostSet()

        #expect(parts.model.phase == .retry(.otherRoom))
        #expect(parts.applied.calls.isEmpty)
        #expect(parts.setup.setupCode != nil)
    }

    @Test("主機設的是別的房間、手機已有這台主機的中繼連線:主機已換掉 app 金鑰,用新金鑰與房間、網址更新那一組,不切換、不丟掉")
    func otherRoomRefreshesAnExistingRelayEntry() async throws {
        let oldAddress = try #require(RelayAddress(keyHash: String(repeating: "11", count: 32), hostPublicKey: Self.hostPublicKey, relayURL: Self.relayURL))
        let host = Self.existingHost().addingConnection(.relay(oldAddress))
        let relayEntryID = try #require(host.connections.last?.id)
        let parts = Self.makeParts(host: host)
        _ = try Self.codeRoom(parts)
        let otherRoomID = String(repeating: "99", count: 32)
        parts.reads.reading = .success(Self.grant(roomID: otherRoomID, relayURL: "https://other-relay.mysub.workers.dev"))

        await parts.model.confirmHostSet()

        #expect(parts.model.phase == .retry(.otherRoom))
        let call = try #require(parts.applied.calls.first)
        #expect(call.appKey == Self.appKey)
        #expect(call.connection == relayEntryID)
        #expect(call.host.connections.count == 2)
        let refreshed = try #require(call.host.connections.first { $0.id == relayEntryID }?.connection.relay)
        #expect(refreshed.keyHash == otherRoomID)
        #expect(refreshed.relayURL == "https://other-relay.mysub.workers.dev")
        #expect(call.host.currentConnectionID == host.currentConnectionID)
        #expect(parts.setup.setupCode != nil)
    }

    @Test("主機不支援 relay_access:引導到主機執行 purrdr pair --wait,進到掃 QR(預期的房間 id 沿用)")
    func unsupportedHostFallsBackToPairing() async throws {
        let parts = Self.makeParts()
        let roomID = try Self.codeRoom(parts)
        parts.reads.reading = .failure(RelayHostSupportError.hostLacksRelay)

        await parts.model.confirmHostSet()

        #expect(parts.model.phase == .needsPairing)
        #expect(parts.setup.step == .scanning)
        #expect(parts.setup.setupCode == nil)
        #expect(parts.applied.calls.isEmpty)
        // 掃到別台主機的 QR 不配對
        parts.setup.pairing.scan(RelaySetupModelTests.invitationLink(roomID: String(repeating: "99", count: 32)))
        await parts.setup.pairing.settled()
        #expect(parts.setup.pairing.phase == .problem(.wrongHost))
        _ = roomID
    }

    @Test("連不上主機:同樣引導重新配對")
    func unreachableHostFallsBackToPairing() async throws {
        let parts = Self.makeParts()
        _ = try Self.codeRoom(parts)
        parts.reads.reading = .failure(HostServiceError.unreachable)

        await parts.model.confirmHostSet()

        #expect(parts.model.phase == .needsPairing)
        #expect(parts.setup.step == .scanning)
    }

    @Test("掃 QR 重新配對的流程照第一台主機:核准後存下主機與 app 金鑰")
    func fallbackPairingStillSavesTheHost() async throws {
        let parts = Self.makeParts()
        let roomID = try Self.codeRoom(parts)
        parts.reads.reading = .failure(HostServiceError.unreachable)
        parts.pairing.statuses = [.approved(deviceToken: "purrdr_dt_abc", appKey: RelaySetupModelTests.appKey)]
        await parts.model.confirmHostSet()

        parts.setup.pairing.scan(RelaySetupModelTests.invitationLink(roomID: roomID))
        await parts.setup.pairing.settled()

        #expect(parts.setup.pairing.phase == .approved)
        #expect(parts.setup.pairing.savedHost?.name == "書房主機")
    }

    @Test("讀到的網址不合規格:不存,改引導重新配對")
    func invalidGrantFallsBack() async throws {
        let parts = Self.makeParts()
        let roomID = try Self.codeRoom(parts)
        parts.reads.reading = .success(Self.grant(roomID: roomID, relayURL: "http://nope"))

        await parts.model.confirmHostSet()

        #expect(parts.model.phase == .needsPairing)
        #expect(parts.applied.calls.isEmpty)
    }

    @Test("存檔失敗:說明失敗、什麼都不切換,設定碼已丟掉")
    func saveFailure() async throws {
        struct Boom: Error {}
        let parts = Self.makeParts()
        let roomID = try Self.codeRoom(parts)
        parts.reads.reading = .success(Self.grant(roomID: roomID))
        parts.applied.failure = Boom()

        await parts.model.confirmHostSet()

        #expect(parts.model.phase == .saveFailed)
    }

    @Test("沒有設定碼(沒選中繼服務)就確認:不讀主機、不換金鑰")
    func requiresASetupCode() async {
        let parts = Self.makeParts()

        await parts.model.confirmHostSet()

        #expect(parts.reads.count == 0)
        #expect(parts.model.phase == .preparing)
    }

    @Test("已經用中繼連線的主機不能改用:不經中繼呼叫 relay.access(換金鑰會關掉自己的連線)")
    func relayHostIsNotEligible() throws {
        let address = try #require(RelayAddress(keyHash: String(repeating: "11", count: 32), hostPublicKey: Self.hostPublicKey, relayURL: Self.relayURL))

        #expect(RelaySwitchModel.canSwitch(Self.existingHost()))
        #expect(!RelaySwitchModel.canSwitch(Self.existingHost(.relay(address))))
    }

    @Test("金鑰不出現在 model 的字串表示")
    func grantIsRedacted() {
        let grant = RelayAccessGrant(relayURL: Self.relayURL, roomID: "room", appKey: Self.appKey, hostPublicKey: Self.hostPublicKey)

        #expect(!"\(grant)".contains(Self.appKey))
        #expect(!String(reflecting: grant).contains(Self.appKey))
    }
}
