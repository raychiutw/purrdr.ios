import Foundation
import PurrdrCore
import Testing

/// 解綁中繼(purrdr.ios#1314):是否一併刪除 Worker 的規則,以及刪除與後台解綁的順序。
@Suite("中繼解綁")
struct RelayUnbinderTests {
    static let accountID = RelayDeployerTests.accountID
    static let deleteURL = "\(RelayDeployerTests.base)/workers/scripts/purrdr-relay?force=true"

    static func binding(shared: Bool = false) -> RelayBinding {
        RelayBinding(accountID: accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", updatedDeviceID: "device-1", sharedWithOtherMembers: shared)
    }

    func makeUnbinder(
        _ routes: [String: RelayDeployResponse] = ["DELETE \(deleteURL)": RelayDeployerTests.cloudflare(#"{"id":"purrdr-relay"}"#)],
        backend: FakeRelayBackend = FakeRelayBackend()
    ) -> (RelayUnbinder, FakeCloudflare, FakeRelayBackend) {
        let cloudflare = FakeCloudflare(routes)
        return (RelayUnbinder(transport: cloudflare, backend: backend), cloudflare, backend)
    }

    @Test("有權杖、沒有其他會員綁定:才提供刪除 Worker")
    func deletionIsOfferedOnlyWithTokenAndNoOtherMembers() {
        #expect(RelayUnbinder.canDeleteWorker(hasToken: true, binding: Self.binding()))
        #expect(RelayUnbinder.canDeleteWorker(hasToken: false, binding: Self.binding()) == false)
        #expect(RelayUnbinder.canDeleteWorker(hasToken: true, binding: Self.binding(shared: true)) == false)
    }

    @Test("勾選刪除:先刪 Cloudflare 的 Worker(帶 force),再通知後台解綁")
    func deletesWorkerThenUnbinds() async throws {
        let (unbinder, cloudflare, backend) = makeUnbinder()
        let result = try await unbinder.unbind(binding: Self.binding(), token: "cf-secret", deleteWorker: true)

        #expect(result == RelayUnbindResult(workerDeleted: true))
        let sent = await cloudflare.requests
        #expect(sent.map { "\($0.method) \($0.url.absoluteString)" } == ["DELETE \(Self.deleteURL)"])
        #expect(sent.first?.headers["Authorization"] == "Bearer cf-secret")
        #expect(await backend.calls == [.unbind])
    }

    @Test("沒勾選刪除:不呼叫 Cloudflare,只解綁")
    func keepsWorkerWhenNotRequested() async throws {
        let (unbinder, cloudflare, backend) = makeUnbinder()
        let result = try await unbinder.unbind(binding: Self.binding(), token: "cf-secret", deleteWorker: false)
        #expect(result == RelayUnbindResult(workerDeleted: false))
        #expect(await cloudflare.requests.isEmpty)
        #expect(await backend.calls == [.unbind])
    }

    @Test("沒有權杖:要求刪除也不刪,只解綁")
    func noTokenNeverDeletes() async throws {
        let (unbinder, cloudflare, backend) = makeUnbinder()
        let result = try await unbinder.unbind(binding: Self.binding(), token: nil, deleteWorker: true)
        #expect(result.workerDeleted == false)
        #expect(await cloudflare.requests.isEmpty)
        #expect(await backend.calls == [.unbind])
    }

    @Test("其他會員也綁在這個 Cloudflare 帳號:要求刪除也不刪(會弄壞對方的中繼)")
    func sharedAccountNeverDeletes() async throws {
        let (unbinder, cloudflare, backend) = makeUnbinder()
        let result = try await unbinder.unbind(binding: Self.binding(shared: true), token: "cf-secret", deleteWorker: true)
        #expect(result.workerDeleted == false)
        #expect(await cloudflare.requests.isEmpty)
        #expect(await backend.calls == [.unbind])
    }

    @Test("Worker 已經不在(404):視為已刪除,繼續解綁")
    func alreadyDeletedWorkerIsFine() async throws {
        let routes = ["DELETE \(Self.deleteURL)": RelayDeployerTests.failure(404, code: 10007, message: "not found")]
        let (unbinder, _, backend) = makeUnbinder(routes)
        let result = try await unbinder.unbind(binding: Self.binding(), token: "t", deleteWorker: true)
        #expect(result.workerDeleted)
        #expect(await backend.calls == [.unbind])
    }

    @Test("刪 Worker 失敗(權限不足):丟錯、後台維持綁定,使用者可取消勾選重試")
    func deleteFailureKeepsBinding() async throws {
        let routes = ["DELETE \(Self.deleteURL)": RelayDeployerTests.failure(403, code: 10000, message: "Authentication error")]
        let (unbinder, _, backend) = makeUnbinder(routes)
        await #expect(throws: RelayDeploymentError.insufficientPermission) {
            try await unbinder.unbind(binding: Self.binding(), token: "t", deleteWorker: true)
        }
        #expect(await backend.calls.isEmpty)
    }

    @Test("權杖失效與連不上 Cloudflare:各自對應的錯誤")
    func deleteErrorsAreClassified() async throws {
        let rejected = ["DELETE \(Self.deleteURL)": RelayDeployerTests.failure(401, code: 1000)]
        let (rejectedUnbinder, _, _) = makeUnbinder(rejected)
        await #expect(throws: RelayDeploymentError.tokenRejected) { try await rejectedUnbinder.unbind(binding: Self.binding(), token: "t", deleteWorker: true) }

        let (unreachableUnbinder, _, _) = makeUnbinder([:])
        await #expect(throws: RelayDeploymentError.unreachable) { try await unreachableUnbinder.unbind(binding: Self.binding(), token: "t", deleteWorker: true) }

        let broken = ["DELETE \(Self.deleteURL)": RelayDeployerTests.failure(500, code: 9999, message: "boom")]
        let (brokenUnbinder, _, _) = makeUnbinder(broken)
        await #expect(throws: RelayDeploymentError.cloudflare(status: 500, code: 9999, message: "boom")) {
            try await brokenUnbinder.unbind(binding: Self.binding(), token: "t", deleteWorker: true)
        }
    }

    @Test("後台解綁失敗:錯誤原樣丟出")
    func backendFailureIsPropagated() async throws {
        let (unbinder, _, _) = makeUnbinder(backend: FakeRelayBackend(unbindError: BackendError.unreachable))
        await #expect(throws: BackendError.unreachable) { try await unbinder.unbind(binding: Self.binding(), token: nil, deleteWorker: false) }
    }
}
