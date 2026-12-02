import Foundation
import PurrdrCore
import PurrdrHTTPS

/// 端到端測試用的真主機服務(#777):啟動 CI 取得的 `purrdr-host-service` 執行檔，背後接 `scripts/e2e/fake-herdr.py`。
///
/// 環境變數 `PURRDR_HOST_SERVICE_BINARY` 沒設就是「沒有真主機服務」:端到端測試略過，CI 另有守門測試不允許略過。
final class RealHostService: @unchecked Sendable {
    static let binaryPath: String? = ProcessInfo.processInfo.environment["PURRDR_HOST_SERVICE_BINARY"].flatMap { $0.isEmpty ? nil : $0 }
    static var isAvailable: Bool { binaryPath != nil }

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
    static func start() throws -> RealHostService {
        let service = try RealHostService()
        try service.startFakeHerdr()
        try service.startService(port: 0)
        return service
    }

    private init() throws {
        root = URL(fileURLWithPath: "/tmp/pe-\(UUID().uuidString.prefix(8))")
        stateDirectory = root.appendingPathComponent("state")
        herdrSocket = root.appendingPathComponent("h.sock")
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

    private func startFakeHerdr() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", Self.fakeHerdrScript.path, "serve", "--socket", herdrSocket.path, "--log", herdrLog.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        fakeHerdr = process
        try Self.waitFor("假 herdr 的 socket") { FileManager.default.fileExists(atPath: herdrSocket.path) }
    }

    /// 以 `port` 啟動主機服務(0 讓系統挑，之後從 `running.json` 讀回);重啟時沿用同一個埠。
    private func startService(port requestedPort: Int) throws {
        guard let binaryPath = Self.binaryPath else { throw E2EError.noBinary }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binaryPath)
        process.arguments = ["--port", "\(requestedPort)", "--state-dir", stateDirectory.path]
        process.environment = [
            "HOME": root.appendingPathComponent("home").path, "HERDR_SOCKET_PATH": herdrSocket.path,
            "PATH": "\(root.appendingPathComponent("bin").path):/usr/bin:/bin:/usr/local/bin",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? FileManager.default.removeItem(at: stateDirectory.appendingPathComponent("running.json"))
        try process.run()
        service = process
        try Self.waitFor("主機服務的 running.json") { runningPort() != nil }
        port = runningPort() ?? requestedPort
        try Self.waitFor("主機服務接受連線") { canConnect() }
    }

    private func runningPort() -> Int? {
        guard let data = try? Data(contentsOf: stateDirectory.appendingPathComponent("running.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["port"] as? Int
    }

    private func canConnect() -> Bool {
        let probe = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(probe) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return result == 0
    }

    /// 結束主機服務(模擬主機重啟或斷線)並以同一個埠、同一個狀態資料夾再啟動:已配對的權杖仍有效。
    func restartService() throws {
        stopService()
        try startService(port: port)
    }

    func stopService() {
        service?.terminate()
        service?.waitUntilExit()
        service = nil
    }

    func shutdown() {
        stopService()
        fakeHerdr?.terminate()
        fakeHerdr?.waitUntilExit()
        try? FileManager.default.removeItem(at: root)
    }

    /// 以主機的 `pair` 指令取一次性配對碼，再經 app 的 `HostServicePairing` 換裝置權杖(與真實配對流程相同)。
    func pairDevice(readOnly: Bool = false) async throws -> PairedDevice {
        let code = try issuePairingCode(readOnly: readOnly)
        return try await HostServicePairing().pair(address: address, pairingCode: code, deviceName: "E2E iPhone")
    }

    private func issuePairingCode(readOnly: Bool) throws -> String {
        guard let binaryPath = Self.binaryPath else { throw E2EError.noBinary }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binaryPath)
        process.arguments = ["pair", "--address", "https://e2e.example.ts.net", "--state-dir", stateDirectory.path] + (readOnly ? ["--read-only"] : [])
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard let line = text.split(separator: "\n").first(where: { $0.contains("Pairing code:") }),
              let code = line.split(separator: " ").dropFirst(2).first
        else { throw E2EError.noPairingCode(text) }
        return String(code)
    }

    /// 已配對的連線:與 app 以 HTTPS 主機連線的方式相同(只是位址是本機)。
    func connection(token: String, heartbeat: HostServiceHeartbeat = .standard) -> HTTPSHostConnection {
        HTTPSHostConnection(address: address, deviceToken: { token }, appVersion: "9.9.9", heartbeat: heartbeat)
    }

    private static func waitFor(_ what: String, timeout: TimeInterval = 20, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw E2EError.timeout(what)
    }

    enum E2EError: Error, CustomStringConvertible {
        case noBinary
        case noPairingCode(String)
        case timeout(String)

        var description: String {
            switch self {
            case .noBinary: "PURRDR_HOST_SERVICE_BINARY 沒設定"
            case .noPairingCode(let output): "讀不到配對碼:\(output)"
            case .timeout(let what): "等不到 \(what)"
            }
        }
    }
}
