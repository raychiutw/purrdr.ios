import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport

/// 端到端測試用的真主機服務(#777):啟動 CI 取得的 `purrdr-host-service` 執行檔，背後接 `scripts/e2e/fake-herdr.py`。
///
/// 環境變數 `PURRDR_HOST_SERVICE_BINARY` 沒設就是「沒有真主機服務」:端到端測試略過，CI 另有守門測試不允許略過。
/// 所有等待都有時限且不佔住 cooperative thread:swift-testing 的 time limit 中斷不了同步阻塞。
final class RealHostService: @unchecked Sendable {
    static let binaryPath: String? = ProcessInfo.processInfo.environment["PURRDR_HOST_SERVICE_BINARY"].flatMap { $0.isEmpty ? nil : $0 }
    static var isAvailable: Bool { binaryPath != nil }

    /// 本機真 herdr 的具名 session(`PURRDR_E2E_HERDR_SESSION`):有設時主機服務接它的 socket,不啟動假 herdr。
    /// 只給本機診斷用(例:遠端開關 Tab 後列表有沒有跟上);CI 不設。session 要先自己開好,測試只開關自己建的 Tab。
    static let realHerdrSession: String? = ProcessInfo.processInfo.environment["PURRDR_E2E_HERDR_SESSION"].flatMap { $0.isEmpty ? nil : $0 }
    static var isRealHerdrAvailable: Bool { isAvailable && realHerdrSession != nil }

    /// 具名 session 的 socket(`herdr session list` 的 socket 欄)。
    static func realHerdrSocket(_ session: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/herdr/sessions/\(session)/herdr.sock")
    }

    /// Claude 對話紀錄的 session(假 herdr 的 `w1:p6`)與它的 cwd 轉成的專案資料夾。
    static let claudeSession = "00000000-0000-0000-0000-000000000001"
    private static let claudeProjectFolder = "-Users-demo-Projects-garden-journal"

    let root: URL
    let herdrLog: URL
    private let stateDirectory: URL
    private let herdrSocket: URL
    private var fakeHerdr: Process?
    private var service: Process?
    private(set) var port: Int = 0

    /// 本機測試位址(`http://127.0.0.1:<port>`)。
    var address: HostServiceAddress {
        HostServiceAddress("http://127.0.0.1:\(port)", policy: .allowsLocalTesting)!
    }

    /// 假 herdr 收到的請求(每行一個 JSON)。
    var herdrRequests: [[String: Any]] {
        guard let text = try? String(contentsOf: herdrLog, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    /// 啟動假 herdr 與主機服務。路徑刻意放短(Unix socket 路徑上限約 104 字元)。
    static func start() async throws -> RealHostService {
        let host = try RealHostService()
        trace("start:\(host.root.path)")
        do {
            if realHerdrSession == nil { try await host.startFakeHerdr() }
            try await host.startService(port: 0)
        } catch {
            await host.shutdown()
            throw error
        }
        trace("start 完成，埠 \(host.port)")
        return host
    }

    private init() throws {
        root = URL(fileURLWithPath: "/tmp/pe-\(UUID().uuidString.prefix(8))")
        stateDirectory = root.appendingPathComponent("state")
        herdrSocket = Self.realHerdrSession.map(Self.realHerdrSocket) ?? root.appendingPathComponent("h.sock")
        herdrLog = root.appendingPathComponent("herdr.ndjson")
        let binDirectory = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: binDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        // 主機服務從 PATH 找 herdr 執行檔(Pane 終端機);wrapper 交給假 herdr 的 terminal 子命令。
        let wrapper = binDirectory.appendingPathComponent("herdr")
        let script = "#!/bin/sh\nexec python3 -I '\(Self.fakeHerdrScript.path)' \"$@\"\n"
        try script.write(to: wrapper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
        try writeClaudeTranscript()
    }

    /// repo 內的假 herdr(從這個檔案的位置往上找，不靠工作目錄)。
    private static var fakeHerdrScript: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/e2e/fake-herdr.py")
    }

    /// repo 同步來的主機服務版本(`vendor/purrdr-host/VERSION` 的 `host_service_version`);
    /// 對主機端主線跑時以 `PURRDR_EXPECTED_HOST_SERVICE_VERSION` 指定主線的版本。
    static func expectedHostServiceVersion() throws -> String {
        if let override = ProcessInfo.processInfo.environment["PURRDR_EXPECTED_HOST_SERVICE_VERSION"], !override.isEmpty { return override }
        let versionFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("vendor/purrdr-host/VERSION")
        let text = try String(contentsOf: versionFile, encoding: .utf8)
        let line = text.split(separator: "\n").first { $0.hasPrefix("host_service_version=") }
        return String(line?.dropFirst("host_service_version=".count) ?? "")
    }

    /// Claude 對話紀錄:主機服務以假 herdr 回報的 session 在 `$HOME/.claude/projects/` 底下定位。
    private func writeClaudeTranscript() throws {
        let folder = root.appendingPathComponent("home/.claude/projects/\(Self.claudeProjectFolder)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lines = [
            #"{"type":"user","message":{"role":"user","content":"整理植物照片"},"uuid":"u1","timestamp":"2026-12-02T01:00:00.000Z"}"#,
            #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"好的,開始整理"}]},"uuid":"a1","timestamp":"2026-12-02T01:00:01.000Z"}"#,
        ]
        try (lines.joined(separator: "\n") + "\n").write(
            to: folder.appendingPathComponent("\(Self.claudeSession).jsonl"), atomically: true, encoding: .utf8)
    }

    /// 對話紀錄檔(`writeClaudeTranscript` 寫的那份)。
    var claudeTranscriptURL: URL {
        root.appendingPathComponent("home/.claude/projects/\(Self.claudeProjectFolder)/\(Self.claudeSession).jsonl")
    }

    /// 在對話紀錄檔尾附加完整的行(模擬 Agent 繼續寫)。
    func appendClaudeTranscript(lines: [String]) throws {
        let handle = try FileHandle(forWritingTo: claudeTranscriptURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
    }

    private func startFakeHerdr() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", Self.fakeHerdrScript.path, "serve", "--socket", herdrSocket.path, "--log", herdrLog.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        fakeHerdr = process
        Self.trace("假 herdr pid \(process.processIdentifier)")
        let socketPath = herdrSocket.path
        try await Self.waitFor("假 herdr 的 socket") { FileManager.default.fileExists(atPath: socketPath) }
    }

    /// 以 `port` 啟動主機服務(0 讓系統挑，之後從 `running.json` 讀回);重啟時沿用同一個埠。
    private func startService(port requestedPort: Int) async throws {
        guard let binaryPath = Self.binaryPath else { throw E2EError.noBinary }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binaryPath)
        process.arguments = ["--port", "\(requestedPort)", "--state-dir", stateDirectory.path]
        process.environment = [
            "HOME": root.appendingPathComponent("home").path, "HERDR_SOCKET_PATH": herdrSocket.path,
            "PATH": Self.realHerdrSession == nil
                ? "\(root.appendingPathComponent("bin").path):/usr/bin:/bin:/usr/local/bin" : "/opt/homebrew/bin:/usr/bin:/bin:/usr/local/bin",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? FileManager.default.removeItem(at: stateDirectory.appendingPathComponent("running.json"))
        try process.run()
        service = process
        Self.trace("主機服務 pid \(process.processIdentifier),要求埠 \(requestedPort)")
        // running.json 在主機服務開始聽之後才寫，讀得到就代表接受連線。
        try await Self.waitFor("主機服務的 running.json") { self.runningPort() != nil }
        port = runningPort() ?? requestedPort
    }

    private func runningPort() -> Int? {
        guard let data = try? Data(contentsOf: stateDirectory.appendingPathComponent("running.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["port"] as? Int
    }

    /// 結束主機服務(模擬主機重啟或斷線)並以同一個埠、同一個狀態資料夾再啟動:已配對的權杖仍有效。
    func restartService() async throws {
        Self.trace("restart 主機服務")
        await stopService()
        try await startService(port: port)
    }

    func stopService() async {
        let process = service
        service = nil
        await Self.stop(process, "主機服務")
    }

    /// 收掉主機服務、假 herdr 與暫存資料夾。呼叫前先斷開連線。
    func shutdown() async {
        Self.trace("shutdown 開始")
        await stopService()
        let herdr = fakeHerdr
        fakeHerdr = nil
        await Self.stop(herdr, "假 herdr")
        try? FileManager.default.removeItem(at: root)
        Self.trace("shutdown 完成")
    }

    /// 配對用的對外位址。驗證碼綁定的是它;實際連線由 `LocalPairingHTTP` 送到本機的埠(相當於 `tailscale serve`)。
    private static let publicAddress = HostServiceAddress("https://e2e.example.ts.net")!

    /// 與使用者的真實配對流程相同:主機開 `pair --wait`、app 送配對碼、在主機的終端機輸入手機上的驗證碼核准。
    /// 沒有承諾揭露的主機服務(`HostServicePairing` 判定為版本太舊)直接核准第一台裝置,或給自己的驗證碼;拿它的權杖測其餘功能。
    func pairDevice(readOnly: Bool = false) async throws -> PairedDevice {
        let screen = try PairingScreen(host: self, readOnly: readOnly)
        do {
            let code = try await screen.pairingCode()
            Self.trace("pair:取得配對碼，換權杖")
            let http = LocalPairingHTTP(port: port)
            let pairing = HostServicePairing(http: http)
            let device: PairedDevice
            let verificationCode: String?
            switch try await pairing.begin(address: Self.publicAddress, pairingCode: code, deviceName: "E2E iPhone") {
            case .started(let started):
                device = try await pairing.reveal(started)
                if case .pending(let code, _, _) = device.approval { verificationCode = code } else { verificationCode = nil }
            case .outdated(let outdated) where outdated.approval == .approved:
                await screen.close()
                Self.trace("pair 完成(主機直接核准)")
                return outdated
            case .outdated(let outdated):
                device = outdated
                verificationCode = http.hostVerificationCode
            }
            guard let verificationCode else { throw E2EError.noVerificationCode }
            try screen.type(verificationCode)
            let approved = await pollUntil(limit: .seconds(10), interval: .milliseconds(100)) {
                (try? await pairing.approvalStatus(address: Self.publicAddress, deviceToken: device.deviceToken)) == .approved
            }
            guard approved else { throw E2EError.timeout("終端機核准") }
            await screen.close()
            Self.trace("pair 完成")
            return device
        } catch {
            await screen.close()
            throw error
        }
    }

    /// 主機的配對畫面(`pair --wait`)。輸出寫到檔案而非 pipe:不必邊跑邊讀，也不會因孫行程繼承 pipe 而等不到 EOF。
    private final class PairingScreen {
        private let process = Process()
        private let input = Pipe()
        private let outputFile: URL

        init(host: RealHostService, readOnly: Bool) throws {
            guard let binaryPath = RealHostService.binaryPath else { throw E2EError.noBinary }
            outputFile = host.root.appendingPathComponent("pair-\(UUID().uuidString.prefix(8)).out")
            _ = FileManager.default.createFile(atPath: outputFile.path, contents: nil)
            let output = try FileHandle(forWritingTo: outputFile)
            defer { try? output.close() }
            process.executableURL = URL(fileURLWithPath: binaryPath)
            process.arguments = ["pair", "--wait", "--address", RealHostService.publicAddress.url.absoluteString, "--state-dir", host.stateDirectory.path]
                + (readOnly ? ["--read-only"] : [])
            process.standardInput = input
            process.standardOutput = output
            process.standardError = output
            try process.run()
            RealHostService.trace("pair 指令 pid \(process.processIdentifier)")
        }

        private var text: String { (try? String(contentsOf: outputFile, encoding: .utf8)) ?? "" }

        func pairingCode() async throws -> String {
            var code: String?
            let found = await pollUntil(limit: .seconds(10), interval: .milliseconds(50)) {
                code = text.split(separator: "\n").first { $0.contains("Pairing code:") }?.split(separator: " ").dropFirst(2).first.map(String.init)
                return code != nil
            }
            guard found, let code else { throw E2EError.noPairingCode(text) }
            return code
        }

        func type(_ line: String) throws {
            try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        }

        /// 關掉輸入(畫面等使用者按 Enter 才結束),再確定行程結束。
        func close() async {
            try? input.fileHandleForWriting.close()
            if await RealHostService.waitForExit(process, timeout: .seconds(2)) { return }
            await RealHostService.stop(process, "pair 指令")
        }
    }

    /// 把送往對外位址的配對請求交給本機的主機服務,並記下它回的驗證碼。
    private final class LocalPairingHTTP: HostServiceHTTPSending, @unchecked Sendable {
        private let port: Int
        private let http = URLSessionHostServiceTransport()
        private let lock = NSLock()
        private var code: String?

        init(port: Int) { self.port = port }

        var hostVerificationCode: String? { lock.withLock { code } }

        private func local(_ url: URL) -> URL {
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            parts.scheme = "http"
            parts.host = "127.0.0.1"
            parts.port = port
            return parts.url!
        }

        func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
            let response = try await http.post(local(url), bearerToken: bearerToken, body: body)
            if let paired = try? JSONDecoder().decode(HostServiceProtocol.PairResponse.self, from: response.body) {
                lock.withLock { code = paired.approval?.verificationCode }
            }
            return response
        }

        func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
            try await http.get(local(url), bearerToken: bearerToken)
        }

        func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
            try await post(url, bearerToken: bearerToken, body: body)
        }

        func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
            try await get(url, bearerToken: bearerToken)
        }
    }

    /// 已配對的連線:與 app 以 HTTPS 主機連線的方式相同(只是位址是本機)。
    func connection(token: String, heartbeat: HostServiceHeartbeat = .standard) -> HTTPSHostConnection {
        HTTPSHostConnection(address: address, deviceToken: { token }, appVersion: "9.9.9", heartbeat: heartbeat)
    }

    // MARK: - 有時限的等待

    private static func waitFor(_ what: String, timeout: Duration = .seconds(20), _ condition: () -> Bool) async throws {
        if await pollUntil(limit: timeout, interval: .milliseconds(50), { condition() }) { return }
        trace("逾時:\(what)")
        throw E2EError.timeout(what)
    }

    /// 等行程結束，逾時回 false。放在 detached task:測試被取消時收尾仍照常等待。
    private static func waitForExit(_ process: Process, timeout: Duration) async -> Bool {
        let box = ProcessBox(process)
        return await Task.detached {
            await pollUntil(limit: timeout, interval: .milliseconds(50), isolation: nil) { !box.process.isRunning }
        }.value
    }

    /// 先 SIGTERM,10 秒內沒結束改 SIGKILL。
    private static func stop(_ process: Process?, _ what: String) async {
        guard let process, process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        if await waitForExit(process, timeout: .seconds(10)) { return }
        trace("\(what)(pid \(pid))收到 SIGTERM 10 秒仍未結束，改送 SIGKILL")
        kill(pid, SIGKILL)
        if !(await waitForExit(process, timeout: .seconds(5))) {
            trace("\(what)(pid \(pid))SIGKILL 後仍未結束")
        }
    }

    /// 在 `timeout` 內等 `operation`;逾時就取消並丟錯，不等它真的結束(不理會取消的 await 也拖不住測試)。
    static func withDeadline<T: Sendable>(
        _ what: String, _ timeout: Duration, _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let gate = ResumeGate()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
            let work = Task {
                do {
                    let value = try await operation()
                    if gate.claim() { continuation.resume(returning: value) }
                } catch {
                    if gate.claim() { continuation.resume(throwing: error) }
                }
            }
            Task {
                // 逾時保護(不是等某件事);共用輪詢會補回行程卡住的時間。
                _ = await pollUntil(limit: timeout) { false }
                guard gate.claim() else { return }
                trace("逾時:\(what)")
                work.cancel()
                continuation.resume(throwing: E2EError.timeout(what))
            }
        }
    }

    // MARK: - 診斷紀錄

    private static let traceLock = NSLock()

    /// 寫一行到 `PURRDR_E2E_TRACE` 指定的檔案(CI 看門狗逾時會印出)。直接寫檔，不經 stdout 緩衝。
    static func trace(_ message: String) {
        guard let path = ProcessInfo.processInfo.environment["PURRDR_E2E_TRACE"], !path.isEmpty else { return }
        traceLock.withLock {
            if !FileManager.default.fileExists(atPath: path) {
                _ = FileManager.default.createFile(atPath: path, contents: nil)
            }
            guard let handle = FileHandle(forWritingAtPath: path) else { return }
            defer { try? handle.close() }
            let line = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(message)\n"
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }

    enum E2EError: Error, CustomStringConvertible {
        case noBinary
        case noPairingCode(String)
        case noVerificationCode
        case timeout(String)

        var description: String {
            switch self {
            case .noBinary: "PURRDR_HOST_SERVICE_BINARY 沒設定"
            case .noPairingCode(let output): "讀不到配對碼:\(output)"
            case .noVerificationCode: "配對沒有驗證碼"
            case .timeout(let what): "等不到 \(what)"
            }
        }
    }
}

/// `Process` 不是 Sendable;只在 detached task 裡讀 `isRunning`。
private final class ProcessBox: @unchecked Sendable {
    let process: Process
    init(_ process: Process) { self.process = process }
}

/// continuation 只能 resume 一次:完成與逾時誰先到誰贏。
private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isClaimed = false

    func claim() -> Bool {
        lock.withLock {
            if isClaimed { return false }
            isClaimed = true
            return true
        }
    }
}
