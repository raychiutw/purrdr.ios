import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 記憶體傳輸替身(#776):測試與 Demo 走同一個 `HostServiceTransport` seam，不開 socket。
@Suite("記憶體主機服務傳輸", .timeLimit(.minutes(1)))
struct InMemoryHostServiceTests {
    private static func connection(over service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    @Test("握手自動回 welcome，帶設定的主機服務版本與唯讀旗標")
    func handshakeReportsConfiguredVersion() async throws {
        let service = InMemoryHostService(hostServiceVersion: "0.19.1", readOnly: true)

        let welcome = try await Self.connection(over: service).hostServiceInfo()

        #expect(welcome.hostServiceVersion == "0.19.1")
        #expect(welcome.readOnly)
        #expect(service.openCount == 1)
    }

    @Test("預設回報同步進來的主機服務版本,不低於 0.19.0")
    func defaultVersionIsTheSyncedHostServiceVersion() async throws {
        let welcome = try await Self.connection(over: InMemoryHostService()).hostServiceInfo()

        let version = try #require(HostServiceVersion(welcome.hostServiceVersion))
        #expect(version >= HostServiceVersion(0, 19, 0))
    }

    @Test("handler 的回應依 request_id 回到呼叫端;requests 不含握手")
    func handlerRepliesAreCorrelated() async throws {
        let service = InMemoryHostService { message in
            guard case .paneRead(let request) = message else { return [] }
            return [.paneReadResult(.init(requestId: request.requestId, text: "hello", screen: "hello", truncated: false))]
        }

        let screen = try await Self.connection(over: service).readPaneScreen(paneID: "w1:p1", lines: 20, format: .text)

        #expect(screen == "hello")
        #expect(service.requests.count == 1)
        #expect(service.received.count == 2)
        #expect(service.requests.first?.requestID != nil)
    }

    @Test("handler 回錯誤訊息:呼叫端丟出對應的主機服務錯誤")
    func handlerErrorsSurface() async throws {
        let service = InMemoryHostService { message in
            guard case .paneSendKeys(let request) = message else { return [] }
            return [.errorMessage(.init(requestId: request.requestId, code: .paneChanged, message: "changed"))]
        }

        await #expect(throws: HostServiceError.paneChanged) {
            try await Self.connection(over: service).sendKeys(paneID: "w1:p1", keys: ["enter"], expecting: SendExpectation(session: "s1"))
        }
    }
}
