import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 啟用中繼模式成功存下時,原本的連線記成先前連線(#1208 C);失敗時什麼都不記。
@MainActor
@Suite("中繼模式:啟用時保留先前連線")
struct RelayActivationPreviousConnectionTests {
    @Test("啟用成功:存下的主機記著原本的 HTTPS 位址與 Port,連線方式是中繼,同一個主機 id(權杖以主機 id 對應、不動)")
    func recordsPreviousOnSuccess() async throws {
        let host = HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net:8443")))
        let (model, recorder) = RelayActivationModelTests.model(host: host)

        await model.activate(name: "Mac")

        let saved = try #require(recorder.saved.first)
        #expect(saved.id == host.id)
        #expect(saved.connectionMethod == .relay)
        #expect(saved.previousConnection(.https) == host.connection)
        #expect(saved.hostIdentityPin == host.hostIdentityPin)
    }

    @Test("連線測試沒過或存不下來:不存、不記先前連線")
    func nothingRecordedOnFailure() async throws {
        let host = HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
        let (model, recorder) = RelayActivationModelTests.model(host: host)
        recorder.verifyError = HostServiceError.unreachable

        await model.activate(name: "Mac")

        #expect(recorder.saved.isEmpty)
        #expect(host.alternateConnections.isEmpty)
    }
}
