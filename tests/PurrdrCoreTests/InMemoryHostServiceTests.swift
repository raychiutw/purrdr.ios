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

    // MARK: - 停住、注入失敗、依操作記錄、舊版主機服務

    private static let paneReadHandler: InMemoryHostService.Handler = { message in
        guard case .paneRead(let request) = message else { return [] }
        return [.paneReadResult(.init(requestId: request.requestId, text: "ok", screen: "ok", truncated: false))]
    }

    private static func waitUntil(_ condition: @Sendable () -> Bool) async throws {
        let deadline = ContinuousClock.now + asyncWaitLimit
        while !condition() {
            guard ContinuousClock.now < deadline else { Issue.record("等不到條件成立"); return }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("hold:該操作的請求被停住不回應,releaseHeld 後才回到呼叫端")
    func heldRequestCompletesOnlyAfterRelease() async throws {
        let service = InMemoryHostService(handler: Self.paneReadHandler)
        let connection = Self.connection(over: service)
        service.hold("pane.read")

        let reading = Task { try await connection.readPaneScreen(paneID: "w1:p1", lines: 5, format: .text) }
        try await Self.waitUntil { service.heldCount == 1 }
        #expect(service.requests(of: "pane.read").count == 1)

        service.releaseHeld()
        let screen = try await reading.value

        #expect(screen == "ok")
        #expect(service.heldCount == 0)
    }

    @Test("hold 只擋下一個該操作的請求,其他操作與之後的請求照常回應")
    func holdAppliesOnlyToNextRequestOfThatOperation() async throws {
        let service = InMemoryHostService { message in
            switch message {
            case .paneRead(let request):
                return [.paneReadResult(.init(requestId: request.requestId, text: "ok", screen: "ok", truncated: false))]
            case .paneSendKeys(let request):
                return [.paneSendKeysResult(.init(requestId: request.requestId))]
            default: return []
            }
        }
        let connection = Self.connection(over: service)
        service.hold("pane.read")

        try await connection.sendKeys(paneID: "w1:p1", keys: ["enter"], expecting: SendExpectation(session: "s1"))
        #expect(service.heldCount == 0)

        let held = Task { try await connection.readPaneScreen(paneID: "w1:p1", lines: 5, format: .text) }
        try await Self.waitUntil { service.heldCount == 1 }
        service.releaseHeld()
        _ = try await held.value

        let second = try await connection.readPaneScreen(paneID: "w1:p1", lines: 5, format: .text)
        #expect(second == "ok")
        #expect(service.heldCount == 0)
    }

    @Test("fail:該操作的下一個請求回指定錯誤,之後恢復正常")
    func injectedFailureHitsOnlyTheNextRequest() async throws {
        let service = InMemoryHostService(handler: Self.paneReadHandler)
        let connection = Self.connection(over: service)
        service.fail("pane.read", code: .paneChanged)

        await #expect(throws: HostServiceError.paneChanged) {
            _ = try await connection.readPaneScreen(paneID: "w1:p1", lines: 5, format: .text)
        }
        let recovered = try await connection.readPaneScreen(paneID: "w1:p1", lines: 5, format: .text)

        #expect(recovered == "ok")
        #expect(service.requests(of: "pane.read").count == 2)
    }

    @Test("requests(of:) 依操作名稱篩選,保留送出順序;握手不算")
    func requestsAreRecordedPerOperation() async throws {
        let service = InMemoryHostService(handler: Self.paneReadHandler)
        let connection = Self.connection(over: service)

        _ = try await connection.readPaneScreen(paneID: "w1:p1", lines: 5, format: .text)
        _ = try await connection.readPaneScreen(paneID: "w1:p2", lines: 7, format: .text)

        let reads = service.requests(of: "pane.read")
        guard reads.count == 2 else { Issue.record("pane.read 請求數:\(reads.count)"); return }
        #expect(service.requests(of: "pane.send_keys").isEmpty)
        #expect(service.requests(of: "hello").isEmpty)
        if case .paneRead(let first) = reads[0], case .paneRead(let second) = reads[1] {
            #expect(first.paneId == "w1:p1")
            #expect(second.paneId == "w1:p2")
        } else {
            Issue.record("請求型別不是 pane.read")
        }
    }

    @Test("舊版主機服務:握手回報低於門檻的版本,連線仍成功")
    func outdatedHostServiceReportsVersionBelowRequirement() async throws {
        let service = InMemoryHostService(hostServiceVersion: InMemoryHostService.outdatedHostServiceVersion)

        let version = try await Self.connection(over: service).hostServiceVersion()

        #expect(version == InMemoryHostService.outdatedHostServiceVersion)
        #expect(!HostServiceRequirement.isSatisfied(by: version))
    }

    @Test("fail 帶 herdr 原碼:呼叫端收到 HerdrError.herdr(原碼與訊息)")
    func injectedHerdrErrorKeepsHerdrCode() async throws {
        let service = InMemoryHostService()
        service.fail("pane.send_keys", code: .herdrError, message: "拒絕", herdrCode: "nope")

        await #expect(throws: HerdrError.herdr(code: "nope", message: "拒絕")) {
            try await Self.connection(over: service).sendKeys(paneID: "w1:p1", keys: ["enter"], expecting: SendExpectation(session: "s1"))
        }
    }

    @Test("setOpenFailure:連不上主機時操作丟出該錯,恢復後可連")
    func openFailureCanBeToggled() async throws {
        let service = InMemoryHostService()
        service.setOpenFailure(HostServiceError.unreachable)

        await #expect(throws: HostServiceError.unreachable) { try await Self.connection(over: service).hostServiceVersion() }

        service.setOpenFailure(nil)
        let version = try await Self.connection(over: service).hostServiceVersion()
        #expect(version == InMemoryHostService.currentHostServiceVersion)
    }

    @Test("unreachable:每個請求立刻失敗,不等逾時")
    func unreachableFailsImmediately() async {
        let connection = Self.connection(over: InMemoryHostService.unreachable())

        await #expect(throws: (any Error).self) { _ = try await connection.readSnapshot() }
    }
}
