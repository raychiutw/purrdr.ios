import Foundation
import PurrdrCore

/// SSH 連線方式的主機連線：包住主機通道，herdr 請求經 `herdr remote-api-bridge`(連線測試與通道生命週期用)。
///
/// 正式 app 的 SSH 主機所有操作都經主機服務(ADR-0018、#783,`ServiceRoutedHostConnection`);這裡不再有對話紀錄的主機腳本與長駐追蹤通道。
///
/// Demo 主機與假主機也是主機通道(回應同樣的指令字串),所以同樣經過這裡。
public struct SSHHostConnection: HostConnection {
    private let channel: any HostChannel
    private let herdr: HerdrInstallation
    /// 期限計時用(測試注入)。
    private let sleep: Sleep
    /// 關鍵 herdr 請求的耗時(#635);`nil` 時不記。
    private let timings: OperationTimingSink?

    public init(
        channel: any HostChannel, herdr: HerdrInstallation = HerdrInstallation(), sleep: @escaping Sleep = Sleeping.task,
        timings: OperationTimingSink? = nil
    ) {
        self.timings = timings
        self.channel = channel
        self.herdr = herdr
        self.sleep = sleep
    }

    public func disconnect() async {
        await channel.disconnect()
    }

    /// keepalive 改用短間隔(聊天畫面可見時)。
    public func beginQuickDisconnectDetection() async {
        await channel.beginQuickDisconnectDetection()
    }

    public func endQuickDisconnectDetection() async {
        await channel.endQuickDisconnectDetection()
    }

    // MARK: - herdr 單次請求

    /// 開一個 bridge、寫一行請求、**不送 EOF**,讀到第一行回應後關閉通道(行為規格 §3.3)。
    /// 經一次性指令的入口(`runOnce`):期限到丟 `HerdrError.deadlineExceeded`(§7.2)。
    public func herdrRequest(_ original: Data, deadline: Duration) async throws -> Data {
        // 續接(#535):`sessions.list` 與 `agent.start` 的 `resume_session` 是主機服務的訊息,在這裡換成主機上的做法。
        let request: Data
        switch try SSHResumeRequest(original) {
        case .passthrough: request = original
        case .rewritten(let rewritten): request = rewritten
        case .sessionsList(let requestID, let cwd, let kind):
            let sessions = try await SSHSessionHistory(channel: channel, sleep: sleep).sessions(cwd: cwd, kind: kind, deadline: deadline)
            return try SSHResumeRequest.sessionsListResponse(requestID: requestID, sessions: sessions)
        }
        do {
            // 關鍵請求記下開通道與整個請求的耗時(#635);快照輪詢這類頻繁的讀取不記。
            guard let timings, let method = Self.method(of: original), Self.timedMethods.contains(method) else {
                return try await channel.runOnce(HerdrCommand.bridge(herdr), deadline: deadline, sleep: sleep) { session in
                    try await session.write(request)
                    return try await Self.firstLine(of: session)
                }
            }
            let clock = ContinuousClock()
            let start = clock.now
            let begunAt = Date()
            return try await OperationTimer.measure("ssh.request \(method)", sink: timings) {
                try await channel.runOnce(HerdrCommand.bridge(herdr), deadline: deadline, sleep: sleep) { session in
                    timings(OperationTiming(name: "ssh.open \(method)", milliseconds: Self.milliseconds(clock.now - start), at: begunAt))
                    try await session.write(request)
                    return try await Self.firstLine(of: session)
                }
            }
        } catch HostCommandError.deadlineExceeded {
            throw HerdrError.deadlineExceeded
        }
    }

    /// 記耗時的 herdr 請求：新增聊天／續接與關閉會用到的(#635)。
    static let timedMethods: Set<String> = ["workspace.create", "tab.create", "agent.start", "agent.get", "agent.prompt", "pane.send_keys", "pane.send_text", "pane.read", "tab.close", "workspace.close"]

    private struct MethodEnvelope: Decodable { var method: String? }

    static func method(of request: Data) -> String? {
        (try? JSONDecoder().decode(MethodEnvelope.self, from: request))?.method
    }

    static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    /// 讀到 stdout 的第一行就停。stdout 沒有任何內容就結束時，帶上 exit code 與 stderr 回報。
    private static func firstLine(of session: any ExecSession) async throws -> Data {
        let result = try await session.read { $0.contains(0x0A) }
        if let newline = result.stdout.firstIndex(of: 0x0A) { return Data(result.stdout[result.stdout.startIndex..<newline]) }
        // herdr 失敗時可能把錯誤 envelope 印在 stderr(行為規格 §3.2)。
        if result.stdout.isEmpty, let envelope = errorEnvelope(in: result.stderr) { return envelope }
        // bridge 連不到 socket = 這個 session 沒有在跑 herdr(行為規格 §3.3)。
        let stderrText = String(decoding: result.stderr, as: UTF8.self)
        if result.stdout.isEmpty, stderrText.contains("failed to connect to remote Herdr API socket") {
            throw HerdrError.herdr(code: "server_not_running", message: stderrText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard !result.stdout.isEmpty else {
            throw HerdrError.noResponse(exitCode: result.exitStatus, stderr: stderrText)
        }
        return result.stdout
    }

    private static func errorEnvelope(in stderr: Data) -> Data? {
        stderr.split(separator: 0x0A).first(where: { $0.first == UInt8(ascii: "{") }).map { Data($0) }
    }

    // MARK: - Agent 事件串流

    /// 跟單次請求一樣開 bridge、寫一行、**不送 EOF**(bridge 在 EOF 時只回 ack 就結束);之後逐行轉出 stdout,
    /// 直到主機那端結束或呼叫端不再讀(此時關閉通道)。stdout 一行都沒有就結束時，先轉出 stderr 的錯誤 envelope,
    /// 再丟 `HerdrError.noResponse`(行為規格 §3.7)。
    public func herdrEvents(_ request: Data) async throws -> AsyncThrowingStream<Data, any Error> {
        let session = try await channel.execute(HerdrCommand.bridge(herdr))
        do {
            try await session.write(request)
        } catch {
            await session.close()
            throw error
        }
        let (lines, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        let reader = Task {
            do {
                try await Self.readLines(from: session, into: continuation)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
            await session.close()
        }
        continuation.onTermination = { _ in
            reader.cancel()
            Task { await session.close() }
        }
        return lines
    }

    private static func readLines(from session: any ExecSession, into continuation: AsyncThrowingStream<Data, any Error>.Continuation) async throws {
        var sawLine = false
        let result = try await session.read { buffer in
            while let newline = buffer.firstIndex(of: 0x0A) {
                continuation.yield(Data(buffer[buffer.startIndex..<newline]))
                buffer.removeSubrange(buffer.startIndex...newline)
                sawLine = true
            }
            return false
        }
        guard !sawLine else { return }
        if let envelope = errorEnvelope(in: result.stderr) { continuation.yield(envelope) }
        throw HerdrError.noResponse(exitCode: result.exitStatus, stderr: String(decoding: result.stderr, as: UTF8.self))
    }

    // MARK: - Pane 終端機

    /// 執行 `herdr terminal session control`(ADR-0005)。
    public func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool) async throws -> PaneTerminalConnection {
        let command = HerdrCommand.terminalSessionControl(target: target, columns: columns, rows: rows, takeover: takeover, herdr: herdr)
        return PaneTerminalConnection(session: try await channel.execute(command))
    }
}
