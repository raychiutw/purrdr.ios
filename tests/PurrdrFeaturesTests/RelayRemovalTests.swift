#if os(macOS)
import Foundation
import Synchronization
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
@testable import PurrdrFeatures
import Testing

/// 刪除中繼主機時撤銷後台中繼配對(#1216):不等待、失敗與沒登入都不擋刪除、失敗進待撤銷清單、結果是固定代碼。
@MainActor
@Suite("刪除中繼主機的撤銷(#1216)")
struct RelayRemovalTests {
    static let keyHash = String(repeating: "ab", count: 32)
    static let address = RelayAddress(keyHash: keyHash, hostPublicKey: String(repeating: "cd", count: 32))!
    static let path = "/v1/members/me/relay-pairings/\(keyHash)"

    final class Calls: Sendable {
        private let log = Mutex<[String]>([])
        var all: [String] { log.withLock { $0 } }
        func add(_ entry: String) { log.withLock { $0.append(entry) } }
    }

    // MARK: 協調器

    @Test("主機這一端先做,最後才撤銷後台配對")
    func hostStepsBeforePairingRevoke() async {
        let calls = Calls()
        let pending = PendingRelayRevocations()
        let cleanup = RelayRemovalCleanup(
            revoke: { _ in calls.add("revoke") }, pending: pending, report: { calls.add("report:\($0.rawValue)") })

        let outcome = await cleanup.run(keyHash: Self.keyHash, hostSteps: { calls.add("host") })

        #expect(outcome == .revoked)
        #expect(calls.all == ["host", "revoke", "report:revoked"])
        #expect(pending.keyHashes.isEmpty)
    }

    @Test("連不上、被拒、逾時:不丟錯,代碼 failed,雜湊進待撤銷清單")
    func failureQueuesForRetry() async {
        let pending = PendingRelayRevocations()
        let cleanup = RelayRemovalCleanup(
            revoke: { _ in throw BackendError.unreachable }, pending: pending, report: { _ in })

        #expect(await cleanup.run(keyHash: Self.keyHash, hostSteps: nil) == .failed)
        #expect(pending.keyHashes == [Self.keyHash])
    }

    @Test("沒登入:略過(代碼 skippedSignedOut),不擋刪除,記進待撤銷清單等登入後補")
    func signedOutSkips() async {
        let pending = PendingRelayRevocations()
        let cleanup = RelayRemovalCleanup(
            revoke: { _ in throw BackendError.signedOut }, pending: pending, report: { _ in })

        #expect(await cleanup.run(keyHash: Self.keyHash, hostSteps: nil) == .skippedSignedOut)
        #expect(pending.keyHashes == [Self.keyHash])
    }

    @Test("主機這一端卡住也不拖住後台撤銷(期限到就往下)")
    func stuckHostStepsDoNotBlock() async {
        let calls = Calls()
        var cleanup = RelayRemovalCleanup(
            revoke: { _ in calls.add("revoke") }, pending: PendingRelayRevocations(), report: { _ in })
        cleanup.hostStepsDeadline = .milliseconds(50)

        let outcome = await cleanup.run(keyHash: Self.keyHash, hostSteps: { try? await Task.sleep(for: .seconds(60)) })

        #expect(outcome == .revoked)
        #expect(calls.all == ["revoke"])
    }

    @Test("重送:成功的從清單拿掉,還失敗的留著")
    func retryClearsSucceeded() async {
        let pending = PendingRelayRevocations()
        pending.add("good")
        pending.add("bad")
        let cleanup = RelayRemovalCleanup(
            revoke: { hash in if hash == "bad" { throw BackendError.unreachable } }, pending: pending, report: { _ in })

        await cleanup.retryPending()

        #expect(pending.keyHashes == ["bad"])
    }

    // MARK: 經 HostsModel 刪除

    func makeModel(signedIn: Bool, deleteReply: HTTPStub.Reply) throws -> (HostsModel, HTTPStub, PendingRelayRevocations, MemoryHostStore, HostConfiguration) {
        let backend = HTTPStub()
        let tokens = InMemoryTokenStore()
        if signedIn {
            try tokens.setRefreshToken("refresh-1")
            backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-2", member: SubscriptionReplies.member)))
        }
        backend.on("DELETE", Self.path, deleteReply)
        let session = MemberSession(transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens)
        let pending = PendingRelayRevocations()
        let runtime = RelayRuntime(session: session, deviceID: { PushDeviceID(rawValue: "6f1c2a4e-3b7d-4c8e-9a10-2b3c4d5e6f70")! })
        let host = HostConfiguration(name: "Studio", connection: .relay(Self.address))
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(),
            hostService: HostServiceAccess(relayRuntime: runtime, pendingRelayRevocations: pending), makeChannel: ChannelFactory().make)
        model.load()
        return (model, backend, pending, store, host)
    }

    func waitForOutcome(_ model: HostsModel) async {
        await pollWhile(interval: .milliseconds(10)) { model.relayRemovalOutcomes.isEmpty }
    }

    @Test("刪除後後台的中繼配對被撤銷,結果代碼 revoked")
    func removalRevokesBackendPairing() async throws {
        let (model, backend, pending, store, host) = try makeModel(signedIn: true, deleteReply: .empty(204))

        _ = try await model.delete(host.id)
        await waitForOutcome(model)

        #expect(backend.requests.contains { $0.method == "DELETE" && $0.path == Self.path })
        #expect(model.relayRemovalOutcomes.map(\.outcome) == [.revoked])
        #expect(pending.keyHashes.isEmpty)
        #expect(store.hosts.isEmpty)
    }

    @Test("後台失敗:主機照樣刪掉,代碼 failed,進待撤銷清單")
    func backendFailureDoesNotBlockRemoval() async throws {
        let (model, _, pending, store, host) = try makeModel(signedIn: true, deleteReply: .json(500, "{}"))

        _ = try await model.delete(host.id)
        await waitForOutcome(model)

        #expect(store.hosts.isEmpty)
        #expect(model.relayRemovalOutcomes.map(\.outcome) == [.failed])
        #expect(pending.keyHashes == [Self.keyHash])
    }

    @Test("沒登入:主機照樣刪掉,代碼 skippedSignedOut,不送撤銷請求")
    func signedOutDoesNotBlockRemoval() async throws {
        let (model, backend, pending, store, host) = try makeModel(signedIn: false, deleteReply: .empty(204))

        _ = try await model.delete(host.id)
        await waitForOutcome(model)

        #expect(store.hosts.isEmpty)
        #expect(model.relayRemovalOutcomes.map(\.outcome) == [.skippedSignedOut])
        #expect(!backend.requests.contains { $0.method == "DELETE" })
        #expect(pending.keyHashes == [Self.keyHash])
    }

    @Test("沒有後台工作階段的組合:略過、不擋刪除")
    func noRuntimeSkips() async throws {
        let host = HostConfiguration(name: "Studio", connection: .relay(Self.address))
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()

        _ = try await model.delete(host.id)

        #expect(store.hosts.isEmpty)
        #expect(model.relayRemovalOutcomes.map(\.outcome) == [.skippedSignedOut])
    }
}
#endif
