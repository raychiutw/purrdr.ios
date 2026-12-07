import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// SSH 登入後換裝置權杖(ADR-0018):exec `purrdr-host-service ssh-pair`,stdin 送請求，stdout 讀結果;權杖存進裝置權杖庫(iOS 是 Keychain)。
@Suite("SSH 換裝置權杖", .timeLimit(.minutes(1)))
struct SSHHostServicePairingTests {
    /// 依序交出的 exec(每次執行一個),並記下指令。
    final class Executions: Sendable {
        private let state = Mutex<(commands: [String], sessions: [ScriptedExecSession])>(([], []))

        init(_ sessions: [ScriptedExecSession]) {
            state.withLock { $0.sessions = sessions }
        }

        var commands: [String] { state.withLock { $0.commands } }

        func execute(_ command: String) throws -> any ExecSession {
            try state.withLock { state in
                state.commands.append(command)
                guard !state.sessions.isEmpty else { throw HostServiceError.connectionLost }
                return state.sessions.removeFirst()
            }
        }
    }

    /// 等 app 送完 stdin(EOF)後回 stdout 與結束碼;回傳 app 寫的內容。
    private static func answer(_ exec: ScriptedExecSession, stdout: String, stderr: String = "", exitCode: Int32 = 0) async -> Data {
        var request = Data()
        for await chunk in exec.stdin { request.append(chunk) }
        if !stdout.isEmpty { exec.sendStdout(Data(stdout.utf8)) }
        if !stderr.isEmpty { exec.sendStderr(stderr) }
        exec.exit(exitCode)
        return request
    }

    private static func object(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    @Test("送裝置名稱、讀主機發的權杖")
    func pairs() async throws {
        let exec = ScriptedExecSession()
        let executions = Executions([exec])
        let pairing = SSHHostServicePairing(execute: { try executions.execute($0) })

        async let request = Self.answer(exec, stdout: #"{"device_id":"dev-1","device_token":"tok-1","read_only":false}"# + "\n")
        let paired = try await pairing.pair(deviceName: "Ray 的 iPhone")

        #expect(paired == PairedDevice(deviceID: "dev-1", deviceToken: "tok-1", readOnly: false))
        #expect(executions.commands == [HostServiceCommand.sshPair])
        let sent = try #require(Self.object(await request))
        #expect(sent["device_name"] as? String == "Ray 的 iPhone")
        #expect(sent["read_only"] == nil)
        #expect(exec.stdinClosed)
    }

    @Test("要唯讀時帶 read_only")
    func readOnly() async throws {
        let exec = ScriptedExecSession()
        let pairing = SSHHostServicePairing(execute: { _ in exec })

        async let request = Self.answer(exec, stdout: #"{"device_id":"dev-2","device_token":"tok-2","read_only":true}"#)
        let paired = try await pairing.pair(deviceName: "iPad", readOnly: true)

        #expect(paired.readOnly)
        #expect(Self.object(await request)?["read_only"] as? Bool == true)
    }

    @Test(
        "失敗：主機服務的錯誤訊息或結束碼換成明確的錯誤",
        arguments: [
            (#"{"type":"error","code":"internal_error","message":"cannot save"}"#, "", Int32(1), HostServiceError.unexpectedResponse as any Error),
            ("", "sh: 1: purrdr-host-service: not found", 127, HostServiceBridgeError.notInstalled),
            ("", "unknown command: ssh-pair", 2, HostServiceBridgeError.updateRequired),
            ("not json", "", 0, HostServiceError.unexpectedResponse),
        ] as [(String, String, Int32, any Error)])
    func failures(stdout: String, stderr: String, exitCode: Int32, expected: any Error) async throws {
        let exec = ScriptedExecSession()
        let pairing = SSHHostServicePairing(execute: { _ in exec })

        async let request = Self.answer(exec, stdout: stdout, stderr: stderr, exitCode: exitCode)
        let thrown = await #expect(throws: (any Error).self) { _ = try await pairing.pair(deviceName: "iPhone") }
        _ = await request

        #expect(thrown.map { "\($0)" } == "\(expected)")
    }

    @Test("權杖庫沒有權杖：經 SSH 換一個存起來，之後直接用存的")
    func pairsOnceAndStores() async throws {
        let host = UUID()
        let store = InMemoryDeviceTokenStore()
        let exec = ScriptedExecSession()
        let executions = Executions([exec])
        let tokens = SSHHostServiceDeviceToken(
            host: host, store: store, pairing: SSHHostServicePairing(execute: { try executions.execute($0) }), deviceName: "iPhone")

        async let answered = Self.answer(exec, stdout: #"{"device_id":"dev-1","device_token":"tok-1","read_only":false}"#)
        let first = try await tokens.token()
        _ = await answered
        let second = try await tokens.token()

        #expect(first == "tok-1" && second == "tok-1")
        #expect(try store.deviceToken(for: host) == "tok-1")
        #expect(executions.commands.count == 1)
    }

    @Test("同時要權杖：只換一次")
    func concurrentRequestsPairOnce() async throws {
        let store = InMemoryDeviceTokenStore()
        let exec = ScriptedExecSession()
        let executions = Executions([exec, ScriptedExecSession()])
        let tokens = SSHHostServiceDeviceToken(
            host: UUID(), store: store, pairing: SSHHostServicePairing(execute: { try executions.execute($0) }), deviceName: "iPhone")

        async let first = tokens.token()
        async let second = tokens.token()
        async let answered = Self.answer(exec, stdout: #"{"device_id":"dev-1","device_token":"tok-1","read_only":false}"#)
        let results = try await [first, second]
        _ = await answered

        #expect(results == ["tok-1", "tok-1"])
        #expect(executions.commands.count == 1)
    }

    @Test("ssh-pair 在期限內沒有結果：以 pairingTimedOut 失敗、關掉 exec,期限是注入的時間")
    func pairingTimesOut() async throws {
        let exec = ScriptedExecSession()
        let waited = Mutex<[Duration]>([])
        let pairing = SSHHostServicePairing(
            execute: { _ in exec }, timeout: .seconds(7), sleep: { duration in waited.withLock { $0.append(duration) } })

        await #expect(throws: HostServiceBridgeError.pairingTimedOut) { _ = try await pairing.pair(deviceName: "iPhone") }

        #expect(waited.withLock { $0 } == [.seconds(7)])
        #expect(exec.closed)
    }

    @Test("換權杖逾時：不存半套的權杖，下一次重新換")
    func timeoutLeavesNoToken() async throws {
        let host = UUID()
        let store = InMemoryDeviceTokenStore()
        let silent = ScriptedExecSession()
        let answering = ScriptedExecSession()
        let executions = Executions([silent, answering])
        let expired = Mutex(true)
        let tokens = SSHHostServiceDeviceToken(
            host: host, store: store,
            pairing: SSHHostServicePairing(
                execute: { try executions.execute($0) }, timeout: .seconds(15),
                // 第一次立刻逾時;之後的期限不會到。
                sleep: { _ in
                    if expired.withLock({ state in defer { state = false }; return state }) { return }
                    try await suspendUntilCancelled()
                }),
            deviceName: "iPhone")

        await #expect(throws: HostServiceBridgeError.pairingTimedOut) { _ = try await tokens.token() }
        #expect(try store.deviceToken(for: host) == nil)
        async let answered = Self.answer(answering, stdout: #"{"device_id":"dev-2","device_token":"tok-2","read_only":false}"#)
        let token = try await tokens.token()
        _ = await answered

        #expect(token == "tok-2")
        #expect(executions.commands.count == 2)
    }

    @Test("已有權杖：不執行任何指令")
    func usesStoredToken() async throws {
        let host = UUID()
        let executions = Executions([])
        let tokens = SSHHostServiceDeviceToken(
            host: host, store: InMemoryDeviceTokenStore(tokens: [host: "stored"]),
            pairing: SSHHostServicePairing(execute: { try executions.execute($0) }), deviceName: "iPhone")

        #expect(try await tokens.token() == "stored")
        #expect(executions.commands.isEmpty)
    }

    @Test("SSH 橋接連線：權杖庫是空的時先換權杖再連，連線帶的是新權杖")
    func bridgeConnectionUsesPairedToken() async throws {
        let host = UUID()
        let store = InMemoryDeviceTokenStore()
        let pairExec = ScriptedExecSession()
        let executions = Executions([pairExec])
        let tokens = SSHHostServiceDeviceToken(
            host: host, store: store, pairing: SSHHostServicePairing(execute: { try executions.execute($0) }), deviceName: "iPhone")
        let seen = Mutex<[String]>([])
        let connection = HTTPSHostConnection(
            transport: RecordingTransport { token in seen.withLock { $0.append(token) } },
            deviceToken: { try await tokens.token() })

        async let answered = Self.answer(pairExec, stdout: #"{"device_id":"dev-1","device_token":"tok-new","read_only":false}"#)
        await #expect(throws: HostServiceError.unreachable) { try await HerdrClient(connection: connection).snapshot() }
        _ = await answered

        #expect(seen.withLock { $0 } == ["tok-new"])
        #expect(try store.deviceToken(for: host) == "tok-new")
    }

    /// 只記下權杖、一律連不上的傳輸。
    struct RecordingTransport: HostServiceTransport {
        let record: @Sendable (String) -> Void

        func open(bearerToken: String) async throws -> any WebSocketSession {
            record(bearerToken)
            throw HostServiceError.unreachable
        }
    }
}
