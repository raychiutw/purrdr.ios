import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Synchronization
import Testing

@testable import PurrdrFeatures

/// 連線方式新增流程(#1432、#1441):新增的種類 × 目前使用的連線,每一格守住同一組不變式。
/// 自己的核准請求不在可處理清單(SSH 兩種不產生請求)、目前使用不變、其他組的憑證與身分沒被讀取或改動、畫面收起後流程仍在。
@MainActor
@Suite("連線方式新增流程:種類 × 目前使用的連線")
struct ConnectionAdditionTableTests {
    typealias Method = HostConfiguration.ConnectionMethod
    nonisolated static let methods: [Method] = [.relay, .https, .openSSH, .tailscaleSSH]

    final class RecordingTokens: DeviceTokenStore {
        let base = InMemoryDeviceTokenStore()
        private let log = Mutex<(touched: [ConnectionID], written: [ConnectionID])>(([], []))
        var touched: [ConnectionID] { log.withLock { $0.touched } }
        var written: [ConnectionID] { log.withLock { $0.written } }
        func reset() { log.withLock { $0 = ([], []) } }

        func deviceToken(for host: UUID, connection: ConnectionID) throws -> String? {
            log.withLock { $0.touched.append(connection) }
            return try base.deviceToken(for: host, connection: connection)
        }

        func setDeviceToken(_ token: String?, for host: UUID, connection: ConnectionID) throws {
            log.withLock {
                $0.touched.append(connection)
                $0.written.append(connection)
            }
            try base.setDeviceToken(token, for: host, connection: connection)
        }
    }

    final class RecordingAppKeys: RelayAppKeyStore {
        private let state = Mutex<(keys: [UUID: String], touches: Int)>(([:], 0))
        var touches: Int { state.withLock { $0.touches } }
        func reset() { state.withLock { $0.touches = 0 } }
        func seed(_ key: String, for host: UUID) { state.withLock { $0.keys[host] = key } }
        func stored(_ host: UUID) -> String? { state.withLock { $0.keys[host] } }

        func appKey(for host: UUID) throws -> String? {
            state.withLock {
                $0.touches += 1
                return $0.keys[host]
            }
        }

        func setAppKey(_ key: String?, for host: UUID) throws {
            state.withLock {
                $0.touches += 1
                $0.keys[host] = key
            }
        }
    }

    final class RecordingSecrets: HostSecretStore {
        private let state = Mutex<(secrets: [UUID: HostSecret], touches: Int)>(([:], 0))
        var touches: Int { state.withLock { $0.touches } }
        func reset() { state.withLock { $0.touches = 0 } }
        func seed(_ secret: HostSecret, for host: UUID) { state.withLock { $0.secrets[host] = secret } }
        func stored(_ host: UUID) -> HostSecret? { state.withLock { $0.secrets[host] } }

        func secret(for host: UUID) throws -> HostSecret? {
            state.withLock {
                $0.touches += 1
                return $0.secrets[host]
            }
        }

        func setSecret(_ secret: HostSecret?, for host: UUID) throws {
            state.withLock {
                $0.touches += 1
                $0.secrets[host] = secret
            }
        }
    }

    @MainActor
    final class RoutedChannels {
        let newHostAddress = "backup-mac"
        var healthy: (any HostChannel)?
        var endpoints: [SSHEndpoint] = []

        func make(_ endpoint: SSHEndpoint, _ pin: HostKeyFingerprint?, _ credential: @escaping SSHCredentialProvider) -> any HostChannel {
            endpoints.append(endpoint)
            guard endpoint.host == newHostAddress, let healthy else { return InertHostChannel() }
            self.healthy = nil
            return healthy
        }
    }

    @MainActor
    final class DialLog {
        var addresses: [HostServiceAddress] = []
    }

    @MainActor
    final class Rig {
        let host: HostConfiguration
        let model: HostsModel
        let store: MemoryHostStore
        let tokens: RecordingTokens
        let appKeys: RecordingAppKeys
        let secrets: RecordingSecrets
        let channels: RoutedChannels
        let http: ApprovalHTTP
        let gate: PollGate
        let relay: FakeRelayPairing
        let dials: DialLog
        private(set) var touchedBeforeSaving: [ConnectionID] = []

        init(current: Method) async throws {
            let host = ConnectionAdditionTableTests.host(current: current)
            let store = MemoryHostStore()
            store.hosts = [host]
            let tokens = RecordingTokens()
            try tokens.base.setDeviceToken("token-current", for: host.id, connection: host.currentConnectionID)
            let appKeys = RecordingAppKeys()
            if current == .relay { appKeys.seed("current-app-key", for: host.id) }
            let secrets = RecordingSecrets()
            if current == .openSSH { secrets.seed(.password("hunter2"), for: host.id) }
            let http = ApprovalHTTP(pairApproval: HTTPSConnectionAdditionTests.pendingOwn, statuses: [HTTPSConnectionAdditionTests.approved])
            let gate = PollGate()
            let relay = FakeRelayPairing()
            relay.keepsOpen = true
            let channels = RoutedChannels()
            let dials = DialLog()
            let connection = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]).connection()
            let access = HostServiceAccess.ungated(
                tokens: tokens, pairing: HostServicePairing(http: http), deviceName: "iPhone",
                makeConnection: { address, _ in
                    dials.addresses.append(address)
                    return connection
                },
                makeBridgeConnection: { _, _ in FailingHostConnection(error: FakeHostConnectionError.unsupported) },
                relayAppKeys: appKeys)
            let model = HostsModel(
                store: store, demoChannel: InertHostChannel(), credentials: HostCredentials(secrets: secrets), hostService: access,
                sleep: { duration in
                    if duration == HostConnectionFlow.approvalPollInterval { await gate.pass() } else { try await suspendUntilCancelled() }
                },
                relayPairing: { invitation, name, onKey in relay.pair(invitation, name, onKey) },
                makeChannel: { channels.make($0, $1, $2) })
            model.relayServices = RelaySetupModelTests.makeParts().binding
            model.load()
            self.host = host
            self.model = model
            self.store = store
            self.tokens = tokens
            self.appKeys = appKeys
            self.secrets = secrets
            self.channels = channels
            self.http = http
            self.gate = gate
            self.relay = relay
            self.dials = dials
        }

        func resetRecords() {
            tokens.reset()
            appKeys.reset()
            secrets.reset()
            channels.endpoints = []
            dials.addresses = []
        }

        func markSaving() {
            touchedBeforeSaving = tokens.touched
        }
    }

    static func host(current: Method) -> HostConfiguration {
        let endpoint = SSHEndpoint(host: "office-mac", username: "ray")
        return switch current {
        case .https:
            HostConfiguration(
                name: "公司桌機", connection: .https(HostServiceAddress("office.tail1234.ts.net")!),
                identityPin: HostEditorModelTests.otherFingerprint)
        case .relay:
            HostConfiguration(name: "公司桌機", connection: .relay(RelayPairingIntoExistingHostTests.address))
        case .tailscaleSSH:
            HostConfiguration(name: "公司桌機", endpoint: endpoint, hostKeyPin: HostEditorModelTests.fingerprint)
        case .openSSH:
            HostConfiguration(name: "公司桌機", endpoint: endpoint, openSSH: .password, hostKeyPin: HostEditorModelTests.fingerprint)
        }
    }

    func watchApprovals(_ rig: Rig) async -> (ConnectionAdditionClaimsTests.ApprovalHost, DeviceApprovalsModel, Task<Void, Never>) {
        let approvalHost = ConnectionAdditionClaimsTests.ApprovalHost()
        let approvals = DeviceApprovalsModel(host: approvalHost, claims: rig.model.connectionAdditions.approvalClaims(forHost: rig.host.id))
        let task = Task { await approvals.observe() }
        await pollWhile(interval: .milliseconds(10)) { approvalHost.subscriptions.withLock { $0 } == 0 }
        approvalHost.push(.snapshot([]))
        await RelayPairingModelTests.waitUntil { approvals.isLive }
        return (approvalHost, approvals, task)
    }

    func push(_ requests: [DeviceApprovalRequest], to approvalHost: ConnectionAdditionClaimsTests.ApprovalHost, model: DeviceApprovalsModel) async {
        let expected = model.pending.count + requests.count
        for request in requests { approvalHost.push(.opened(request)) }
        await pollWhile { model.pending.count != expected }
    }

    static let own = ConnectionAdditionClaimsTests.request("own")
    static let ipad = ConnectionAdditionClaimsTests.request("ipad", name: "Ray 的 iPad")

    static func isWaiting(_ phase: ConnectionAdditionPhase) -> Bool {
        if case .waitingForApproval = phase { true } else { false }
    }

    @Test("每一格:自己的請求不可處理、目前使用不變、其他組憑證與身分不被碰、畫面收起後流程仍在", arguments: methods, methods)
    func additionKeepsTheInvariants(adding: Method, current: Method) async throws {
        let rig = try await Rig(current: current)
        let (approvalHost, approvals, watching) = await watchApprovals(rig)
        defer { watching.cancel() }
        rig.resetRecords()

        guard let addition = rig.model.connectionAdditions.begin(adding, on: rig.host) else {
            #expect(adding == .relay && current == .relay, "只有已有中繼那組時不提供新增中繼")
            await push([Self.ipad], to: approvalHost, model: approvals)
            #expect(approvals.actionable.map(\.id) == ["ipad"])
            #expect(rig.store.hosts == [rig.host])
            #expect(rig.tokens.touched.isEmpty)
            #expect(rig.appKeys.touches == 0)
            #expect(rig.secrets.touches == 0)
            return
        }

        switch adding {
        case .relay:
            try await runRelay(addition, rig: rig, approvalHost: approvalHost, approvals: approvals)
        case .https:
            try await runHTTPS(addition, rig: rig, approvalHost: approvalHost, approvals: approvals)
        case .tailscaleSSH, .openSSH:
            try await runSSH(addition, rig: rig, approvalHost: approvalHost, approvals: approvals)
        }

        #expect(addition.phase == .completed)
        #expect(rig.model.connectionAdditions.inProgress(for: rig.host.id) == nil)
        let saved = try #require(rig.store.hosts.first)
        #expect(rig.store.hosts.count == 1)
        #expect(saved.currentConnectionID == rig.host.currentConnectionID)
        #expect(saved.connections.count == 2)
        #expect(saved.connections.first { $0.id == rig.host.currentConnectionID } == rig.host.connections[0])
        #expect(saved.connections.last?.connection.method == adding)
        #expect(rig.model.connectionProbes[rig.host.id] == nil)

        #expect(!rig.touchedBeforeSaving.contains(rig.host.currentConnectionID), "新增途中讀或寫了目前使用那組的權杖")
        #expect(!rig.tokens.written.contains(rig.host.currentConnectionID), "改了目前使用那組的權杖")
        #expect(try rig.tokens.base.deviceToken(for: rig.host.id, connection: rig.host.currentConnectionID) == "token-current")
        if adding != .relay { #expect(rig.appKeys.touches == 0, "讀或寫了中繼那組的 app 金鑰") }
        if current == .relay { #expect(rig.appKeys.stored(rig.host.id) == "current-app-key") }
        #expect(rig.secrets.touches == 0, "讀或寫了 SSH 的祕密")
        if current == .openSSH { #expect(rig.secrets.stored(rig.host.id) == .password("hunter2")) }
        #expect(rig.http.revokeCount == 0)
    }

    func runRelay(
        _ addition: ConnectionAddition, rig: Rig, approvalHost: ConnectionAdditionClaimsTests.ApprovalHost, approvals: DeviceApprovalsModel
    ) async throws {
        let setup = try #require(addition.relaySetup)
        setup.select(accountID: RelaySetupModelTests.accountID)
        let roomID = try #require(setup.setupCode?.roomID)
        setup.beginScanning()
        #expect(setup.pairing.scan(RelaySetupModelTests.invitationLink(roomID: roomID)))
        await RelayPairingModelTests.waitUntil { rig.relay.invitations.count == 1 }
        rig.relay.send(.pending(verificationCode: "482913", expiresAt: "2099-01-01T00:00:00Z", approvalID: "own"))
        await pollWhile { !Self.isWaiting(addition.phase) }
        #expect(Self.isWaiting(addition.phase))

        await push([Self.own, Self.ipad], to: approvalHost, model: approvals)
        #expect(approvals.actionable.map(\.id) == ["ipad"])

        #expect(rig.model.connectionAdditions.inProgress(for: rig.host.id) === addition)

        rig.markSaving()
        rig.relay.send(.approved(deviceToken: "relay-token", appKey: RelaySetupModelTests.appKey))
        await pollWhile { Self.isWaiting(addition.phase) }
        #expect(approvals.actionable.map(\.id) == ["ipad"])
        let relayID = try #require(rig.store.hosts.first?.connections.last?.id)
        #expect(try rig.tokens.base.deviceToken(for: rig.host.id, connection: relayID) == "relay-token")
    }

    func runHTTPS(
        _ addition: ConnectionAddition, rig: Rig, approvalHost: ConnectionAdditionClaimsTests.ApprovalHost, approvals: DeviceApprovalsModel
    ) async throws {
        let form = try #require(addition.httpsForm)
        form.address = "studio.tail1234.ts.net"
        form.pairingCode = "K7QM-2XPA"
        let testing = Task { await form.test() }
        await pollWhile { !Self.isWaiting(addition.phase) }
        #expect(Self.isWaiting(addition.phase))

        await push([Self.own, Self.ipad], to: approvalHost, model: approvals)
        #expect(approvals.actionable.map(\.id) == ["ipad"])

        form.screenClosed()
        #expect(rig.model.connectionAdditions.inProgress(for: rig.host.id) === addition)

        await rig.gate.open()
        await testing.value
        #expect(rig.dials.addresses.allSatisfy { $0 == HostServiceAddress("studio.tail1234.ts.net") })
        rig.markSaving()
        let saved = try #require(addition.save())
        #expect(approvals.actionable.map(\.id) == ["ipad"])
        #expect(try rig.tokens.base.deviceToken(for: rig.host.id, connection: saved.connections[1].id) == "token-new")
    }

    func runSSH(
        _ addition: ConnectionAddition, rig: Rig, approvalHost: ConnectionAdditionClaimsTests.ApprovalHost, approvals: DeviceApprovalsModel
    ) async throws {
        let form = try #require(addition.sshForm)
        form.address = rig.channels.newHostAddress
        form.username = "demo"
        if addition.method == .openSSH {
            form.authentication = .deviceKey
            await form.loadDeviceKey()
        }
        rig.channels.healthy = await HostEditorModelTests.healthyHost()

        form.screenClosed()
        #expect(rig.model.connectionAdditions.inProgress(for: rig.host.id) === addition)

        await push([Self.ipad], to: approvalHost, model: approvals)
        var phases: [ConnectionAdditionPhase] = [addition.phase]
        await form.test()
        phases.append(addition.phase)
        #expect(rig.channels.endpoints.allSatisfy { $0.host == rig.channels.newHostAddress })
        rig.markSaving()
        #expect(addition.save() != nil)

        #expect(!phases.contains(where: Self.isWaiting))
        #expect(addition.approvalID == nil)
        #expect(approvals.actionable.map(\.id) == ["ipad"])
        #expect(rig.http.statusPolls == 0)
    }
}
