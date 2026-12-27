import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 主機沒有 herdr 時(#1580、purrdr.host ADR-0040):握手、錯誤、`herdr.setup` 與 `herdr.setup.status`。SSH 橋接、中繼與 HTTPS 共用。
@Suite("herdr 還沒準備好:主機服務")
struct HTTPSHerdrSetupTests {
    private static let emptySnapshot = HostSnapshot(version: "0.9.5", workspaces: [], agents: [])

    /// 主機依目前的狀態回 `agents.list`;`setup` 是 `herdr.setup`／`status` 的回應。
    private final class Host: Sendable {
        let service: InMemoryHostService
        let state: Mutex<HostServiceProtocol.HerdrReadiness?>
        let setup = Mutex<(phase: HostServiceProtocol.HerdrSetupPhase, failure: HostServiceProtocol.HerdrSetupFailure?, detail: String?)>((.idle, nil, nil))

        init(_ state: HostServiceProtocol.HerdrReadiness?, features: [String] = ["herdr_setup"], readOnly: Bool = false, system: String? = "linux") {
            let box = Mutex<Host?>(nil)
            service = InMemoryHostService(readOnly: readOnly, features: features) { message in
                box.withLock { $0 }?.reply(to: message) ?? []
            }
            self.state = Mutex(state)
            service.setHerdrState(state, system: system)
            box.withLock { $0 = self }
        }

        func set(_ newState: HostServiceProtocol.HerdrReadiness, system: String? = "linux") {
            state.withLock { $0 = newState }
            service.setHerdrState(newState, system: system)
        }

        private func reply(to message: HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage] {
            let state = state.withLock { $0 }
            let setup = setup.withLock { $0 }
            switch message {
            case .agentsList(let request):
                if state == nil || state == .ready {
                    return [.agentsListResult(.init(requestId: request.requestId, snapshot: HTTPSHerdrSetupTests.emptySnapshot))]
                }
                return [.errorMessage(.init(requestId: request.requestId, code: .herdrUnavailable, message: "no herdr", herdrState: state))]
            case .herdrSetup(let request):
                return [.herdrSetupResult(.init(requestId: request.requestId, phase: setup.phase, herdrState: state ?? .ready, failure: setup.failure, detail: setup.detail))]
            case .herdrSetupStatus(let request):
                return [.herdrSetupStatusResult(.init(requestId: request.requestId, phase: setup.phase, herdrState: state ?? .ready, failure: setup.failure, detail: setup.detail))]
            case .fileUploadStart(let request):
                return [.fileUploadStartResult(.init(requestId: request.requestId, uploadId: "u1"))]
            case .fileUploadChunk(let request):
                return [.fileUploadChunkResult(.init(requestId: request.requestId, uploadId: "u1", received: 5, path: "/Users/demo/.purrdr/uploads/a.txt"))]
            default:
                return InMemoryHostService.rejectsUnhandled(message)
            }
        }
    }

    @Test("握手帶 accepts_herdr_state")
    func helloAcceptsHerdrState() async throws {
        let host = Host(.ready)
        _ = try await host.service.connection().hostServiceInfo()

        let hello = try #require(host.service.received.compactMap { if case .hello(let hello) = $0 { hello } else { nil } }.first)
        #expect(hello.acceptsHerdrState == true)
    }

    struct StateCase: Sendable, CustomTestStringConvertible {
        let wire: HostServiceProtocol.HerdrReadiness?
        let expected: HerdrUnreadiness
        var testDescription: String { wire?.rawValue ?? "沒回報(舊版主機服務)" }
    }

    @Test("herdr_unavailable 帶出主機回報的原因,沒回報是判斷不了", arguments: [
        StateCase(wire: .notInstalled, expected: .notInstalled),
        StateCase(wire: .notRunning, expected: .notRunning),
        StateCase(wire: .unknown, expected: .undetermined),
        StateCase(wire: .unrecognized, expected: .undetermined),
        StateCase(wire: .ready, expected: .undetermined),
        StateCase(wire: nil, expected: .undetermined),
    ])
    func errorCarriesReason(_ testCase: StateCase) async throws {
        let service = InMemoryHostService { message in
            [.errorMessage(.init(requestId: message.requestID, code: .herdrUnavailable, message: "no herdr", herdrState: testCase.wire))]
        }

        await #expect(throws: HostServiceError.herdrUnavailable(testCase.expected)) { try await service.connection().readSnapshot() }
    }

    @Test("握手時 herdr 還沒好、後來好了:同一條連線直接可用,不重撥;版本還不知道(只在握手回報)")
    func readyWithoutRedial() async throws {
        let host = Host(.notRunning)
        let connection = host.service.connection()
        _ = try await connection.hostServiceInfo()

        host.set(.ready)
        let snapshot = try await connection.readSnapshot()
        _ = try await connection.herdrSetupStatus()

        #expect(snapshot.version == "")
        #expect(try await connection.herdrVersion() == "")
        #expect(host.service.openCount == 1)
    }

    @Test("傳檔進行中 herdr 變成可用:傳輸不中斷、沒有第二次撥號")
    func uploadSurvivesHerdrBecomingReady() async throws {
        let host = Host(.notRunning)
        let connection = host.service.connection()
        _ = try await connection.hostServiceInfo()
        host.service.hold("file.upload.chunk")
        let name = try #require(HostUploadName("a.txt"))
        let upload = Task { try await connection.upload(Data("hello".utf8), named: name) }
        try #require(await pollUntil { host.service.heldCount == 1 })

        host.set(.ready)
        _ = try await connection.herdrSetupStatus()
        _ = try await connection.readSnapshot()
        host.service.releaseHeld()

        #expect(try await upload.value == "/Users/demo/.purrdr/uploads/a.txt")
        #expect(host.service.openCount == 1)
    }

    @Test("版本空字串不算 herdr 太舊;herdr 還沒好時問版本回原因,不回空字串")
    func emptyVersionIsNotAVersion() async throws {
        #expect(HerdrVersion("") == nil)
        let host = Host(.notInstalled)

        await #expect(throws: HostServiceError.herdrUnavailable(.notInstalled)) { try await host.service.connection().herdrVersion() }
    }

    struct SupportCase: Sendable, CustomTestStringConvertible {
        let system: String?
        let expected: HostOperatingSystem?
        let unrecognized: Bool
        var testDescription: String { system ?? "沒回報" }
    }

    @Test("能力與作業系統讀握手;不認得的作業系統留空並記下", arguments: [
        SupportCase(system: "macos", expected: .macOS, unrecognized: false),
        SupportCase(system: "linux", expected: .linux, unrecognized: false),
        SupportCase(system: "windows", expected: .windows, unrecognized: false),
        SupportCase(system: "freebsd", expected: nil, unrecognized: true),
        SupportCase(system: nil, expected: nil, unrecognized: false),
    ])
    func supportReadsWelcome(_ testCase: SupportCase) async throws {
        let host = Host(.notInstalled, readOnly: true, system: testCase.system)

        let support = try await host.service.connection().herdrSetupSupport()

        #expect(support == HerdrSetupSupport(system: testCase.expected, canSetUp: true, isReadOnly: true, hasUnrecognizedValue: testCase.unrecognized))
    }

    @Test("握手就被拒(舊版主機服務沒有 herdr):不能代勞,不是錯誤")
    func oldHostServiceCannotSetUp() async throws {
        let transport = RejectingHelloTransport()
        let connection = HTTPSHostConnection(transport: transport, deviceToken: { "token-ok" })

        let support = try await connection.herdrSetupSupport()
        let report = try await connection.herdrSetupStatus()

        #expect(support == HerdrSetupSupport(system: nil, canSetUp: false, isReadOnly: false))
        #expect(report == HerdrSetupReport(.notReady(.undetermined, .idle)))
    }

    struct ReportCase: Sendable, CustomTestStringConvertible {
        let state: HostServiceProtocol.HerdrReadiness
        let phase: HostServiceProtocol.HerdrSetupPhase
        var failure: HostServiceProtocol.HerdrSetupFailure?
        let expected: HerdrSetupReport
        var testDescription: String { "\(state.rawValue)／\(phase.rawValue)／\(failure?.rawValue ?? "-")" }
    }

    static let reportCases: [ReportCase] = [
        ReportCase(state: .ready, phase: .done, expected: .init(.ready)),
        ReportCase(state: .ready, phase: .idle, expected: .init(.ready)),
        ReportCase(state: .ready, phase: .installing, expected: .init(.ready)),
        ReportCase(state: .notInstalled, phase: .idle, expected: .init(.notReady(.notInstalled, .idle))),
        ReportCase(state: .notInstalled, phase: .installing, expected: .init(.notReady(.notInstalled, .installing))),
        ReportCase(state: .notRunning, phase: .starting, expected: .init(.notReady(.notRunning, .starting))),
        ReportCase(state: .unknown, phase: .done, expected: .init(.notReady(.undetermined, .idle))),
        ReportCase(state: .notInstalled, phase: .failed, failure: .network, expected: .init(.notReady(.notInstalled, .failed(.network, detail: "d")))),
        ReportCase(state: .notInstalled, phase: .failed, failure: .verification, expected: .init(.notReady(.notInstalled, .failed(.verification, detail: "d")))),
        ReportCase(state: .notInstalled, phase: .failed, failure: .permission, expected: .init(.notReady(.notInstalled, .failed(.permission, detail: "d")))),
        ReportCase(state: .notInstalled, phase: .failed, failure: .unsupportedSystem, expected: .init(.notReady(.notInstalled, .failed(.unsupportedSystem, detail: "d")))),
        ReportCase(state: .notRunning, phase: .failed, failure: .startFailed, expected: .init(.notReady(.notRunning, .failed(.startFailed, detail: "d")))),
        ReportCase(state: .notRunning, phase: .failed, failure: .timeout, expected: .init(.notReady(.notRunning, .failed(.timeout, detail: "d")))),
        ReportCase(state: .notRunning, phase: .failed, failure: .other, expected: .init(.notReady(.notRunning, .failed(.other, detail: "d")))),
        ReportCase(state: .notRunning, phase: .failed, failure: nil, expected: .init(.notReady(.notRunning, .failed(.other, detail: "d")))),
        ReportCase(state: .notRunning, phase: .failed, failure: .unrecognized, expected: .init(.notReady(.notRunning, .failed(.other, detail: "d")), hasUnrecognizedValue: true)),
        ReportCase(state: .unrecognized, phase: .idle, expected: .init(.notReady(.undetermined, .idle), hasUnrecognizedValue: true)),
        ReportCase(state: .notInstalled, phase: .unrecognized, expected: .init(.notReady(.notInstalled, .idle), hasUnrecognizedValue: true)),
    ]

    @Test("進度與狀態的對應", arguments: reportCases)
    func reportMapping(_ testCase: ReportCase) async throws {
        let host = Host(testCase.state)
        host.setup.withLock { $0 = (testCase.phase, testCase.failure, testCase.failure == nil && testCase.phase != .failed ? nil : "d") }
        let connection = host.service.connection()

        #expect(try await connection.herdrSetupStatus() == testCase.expected)
        #expect(try await connection.startHerdrSetup() == testCase.expected)
    }

    @Test("沒有 herdr_setup 的主機:不送 herdr.setup;狀態改以讀 Agent 列表判斷")
    func withoutCapability() async throws {
        let host = Host(.notRunning, features: [])
        let connection = host.service.connection()

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.herdrSetup, installedVersion: InMemoryHostService.currentHostServiceVersion)) {
            try await connection.startHerdrSetup()
        }
        #expect(try await connection.herdrSetupStatus() == HerdrSetupReport(.notReady(.notRunning, .idle)))
        host.set(.ready)
        #expect(try await connection.herdrSetupStatus() == HerdrSetupReport(.ready))
        #expect(!host.service.received.contains { if case .herdrSetup = $0 { true } else if case .herdrSetupStatus = $0 { true } else { false } })
    }

    @Test("唯讀裝置代裝:主機回 read_only_device")
    func readOnlyDevice() async throws {
        let service = InMemoryHostService(readOnly: true, features: ["herdr_setup"]) { message in
            [.errorMessage(.init(requestId: message.requestID, code: .readOnlyDevice, message: "read only"))]
        }

        await #expect(throws: HostServiceError.readOnlyDevice) { try await service.connection().startHerdrSetup() }
    }

    @Test("herdr 沒裝的主機握手成功:撥號事件是連上,不是失敗(自動備援不換組)")
    func dialIsConnected() async throws {
        let host = Host(.notInstalled)
        let connection = host.service.connection()
        let events = Mutex<[DialEvent]>([])
        connection.attachDialEvents { event in events.withLock { $0.append(event) } }

        await #expect(throws: HostServiceError.herdrUnavailable(.notInstalled)) { try await connection.readSnapshot() }

        #expect(events.withLock { $0 } == [.connected])
    }
}

/// 舊版主機服務:herdr 不能用時 `hello` 直接回 `herdr_unavailable`,沒有 `welcome`。
private struct RejectingHelloTransport: HostServiceTransport {
    func open(bearerToken: String) async throws -> any WebSocketSession { RejectingSocket() }
}

private final class RejectingSocket: WebSocketSession {
    private let inbox: AsyncStream<WebSocketMessage>
    private let outbox: AsyncStream<WebSocketMessage>.Continuation

    init() { (inbox, outbox) = AsyncStream<WebSocketMessage>.makeStream() }

    func send(_ text: String) async throws {
        guard let message = try? JSONDecoder().decode(HostServiceProtocol.ClientMessage.self, from: Data(text.utf8)) else { return }
        let reply = HostServiceProtocol.ServerMessage.errorMessage(.init(requestId: message.requestID, code: .herdrUnavailable, message: "no herdr"))
        guard let data = try? JSONEncoder().encode(reply) else { return }
        outbox.yield(.text(String(decoding: data, as: UTF8.self)))
    }

    func receive() async throws -> WebSocketMessage {
        var iterator = inbox.makeAsyncIterator()
        return await iterator.next() ?? .closed(code: nil)
    }

    func sendPing() async throws {}
    func close() async { outbox.finish() }
}
