import Foundation
import PurrdrCore
import Testing

/// 明確刪除 Cloudflare 上的 Worker(purrdr.ios#1329):只呼叫 Cloudflare,不碰後台。
@Suite("中繼 Worker 刪除")
struct RelayWorkerRemoverTests {
    static let accountID = RelayDeployerTests.accountID
    static let deleteURL = "\(RelayDeployerTests.base)/workers/scripts/purrdr-relay?force=true"

    func makeRemover(_ routes: [String: CloudflareResponse] = ["DELETE \(deleteURL)": RelayDeployerTests.cloudflare(#"{"id":"purrdr-relay"}"#)]) -> (RelayWorkerRemover, FakeCloudflare) {
        let cloudflare = FakeCloudflare(routes)
        return (RelayWorkerRemover(transport: cloudflare), cloudflare)
    }

    @Test("刪除:帶 force 對該帳號的 purrdr-relay 發 DELETE,用該帳號的權杖")
    func deletesWorkerWithForce() async throws {
        let (remover, cloudflare) = makeRemover()
        try await remover.deleteWorker(accountID: Self.accountID, token: "cf-secret")

        let sent = await cloudflare.requests
        #expect(sent.map { "\($0.method) \($0.url.absoluteString)" } == ["DELETE \(Self.deleteURL)"])
        #expect(sent.first?.headers["Authorization"] == "Bearer cf-secret")
    }

    @Test("Worker 已經不在(404):視為已刪除")
    func alreadyDeletedWorkerIsFine() async throws {
        let (remover, _) = makeRemover(["DELETE \(Self.deleteURL)": RelayDeployerTests.failure(404, code: 10007, message: "not found")])
        try await remover.deleteWorker(accountID: Self.accountID, token: "t")
    }

    @Test("權限不足:丟錯")
    func forbidden() async throws {
        let (remover, _) = makeRemover(["DELETE \(Self.deleteURL)": RelayDeployerTests.failure(403, code: 10000, message: "Authentication error")])
        await #expect(throws: RelayDeploymentError.insufficientPermission) { try await remover.deleteWorker(accountID: Self.accountID, token: "t") }
    }

    @Test("權杖失效、連不上、其他錯誤:各自對應的錯誤")
    func errorsAreClassified() async throws {
        let (rejected, _) = makeRemover(["DELETE \(Self.deleteURL)": RelayDeployerTests.failure(401, code: 1000)])
        await #expect(throws: RelayDeploymentError.tokenRejected) { try await rejected.deleteWorker(accountID: Self.accountID, token: "t") }

        let (unreachable, _) = makeRemover([:])
        await #expect(throws: RelayDeploymentError.unreachable) { try await unreachable.deleteWorker(accountID: Self.accountID, token: "t") }

        let (broken, _) = makeRemover(["DELETE \(Self.deleteURL)": RelayDeployerTests.failure(500, code: 9999, message: "boom")])
        await #expect(throws: RelayDeploymentError.cloudflare(status: 500, code: 9999, message: "boom")) {
            try await broken.deleteWorker(accountID: Self.accountID, token: "t")
        }
    }
}
