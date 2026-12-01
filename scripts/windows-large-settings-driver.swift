// windows-large-settings-repro.py 的 Swift 端:在可攜核心上跑 app 真正的程式(ClaudePlanUsageHost／ReversibleHostWrite／
// HostFiles／WindowsHostChannel),把 app 實際送出的指令與 stdin 腳本交給檔案橋(/bridge),由 Windows 主機上的 Python 交給真的
// PowerShell 執行,輸出再回給 app。主機狀態的檢查(snapshot 比對)由 Python 做,結果以 control 回應傳回。
import Foundation
@testable import PurrdrCore
@testable import PurrdrSSH
import Testing

struct BridgeRequest: Codable {
    var kind: String
    var command = ""
    var stdin = ""
    var op = ""
    var size = 0
}

struct BridgeResponse: Codable {
    var stdout = ""
    var stderr = ""
    var exit: Int32 = 0
    var ok = true
    var detail = ""

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stdout = try container.decodeIfPresent(String.self, forKey: .stdout) ?? ""
        stderr = try container.decodeIfPresent(String.self, forKey: .stderr) ?? ""
        exit = try container.decodeIfPresent(Int32.self, forKey: .exit) ?? 0
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
    }
}

struct BridgeTimeout: Error {}

/// 以檔案往返的橋:`req-N.json` → `resp-N.json`。同步等待，所以 plan 閉包裡也能呼叫。
final class Bridge: @unchecked Sendable {
    static let shared = Bridge()
    private let directory = URL(fileURLWithPath: "/bridge")
    private let lock = NSLock()
    private var counter = 0

    func call(_ request: BridgeRequest) throws -> BridgeResponse {
        lock.lock()
        counter += 1
        let number = counter
        lock.unlock()
        let pending = directory.appendingPathComponent("req-\(number).tmp")
        try JSONEncoder().encode(request).write(to: pending)
        try FileManager.default.moveItem(at: pending, to: directory.appendingPathComponent("req-\(number).json"))
        let responseURL = directory.appendingPathComponent("resp-\(number).json")
        let deadline = Date().addingTimeInterval(600)
        while Date() < deadline {
            if let data = try? Data(contentsOf: responseURL), let response = try? JSONDecoder().decode(BridgeResponse.self, from: data) {
                return response
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw BridgeTimeout()
    }

    func control(_ op: String, size: Int = 0) throws -> BridgeResponse {
        try call(BridgeRequest(kind: "control", op: op, size: size))
    }
}

struct BridgeChannel: HostChannel {
    let bridge: Bridge

    func execute(_ command: String) async throws -> any ExecSession { BridgeSession(bridge: bridge, command: command) }
    func openPTY(_ request: PTYRequest) async throws -> any PTYSession { throw BridgeTimeout() }
}

actor BridgeSession: ExecSession {
    nonisolated let output: AsyncThrowingStream<ExecOutput, any Error>
    private let continuation: AsyncThrowingStream<ExecOutput, any Error>.Continuation
    private let bridge: Bridge
    private let command: String
    private var input = Data()
    private var sent = false

    init(bridge: Bridge, command: String) {
        self.bridge = bridge
        self.command = command
        (output, continuation) = AsyncThrowingStream.makeStream()
    }

    func write(_ data: Data) async throws { input.append(data) }

    func closeStdin() async {
        guard !sent else { return }
        sent = true
        let request = BridgeRequest(kind: "exec", command: command, stdin: input.base64EncodedString())
        let bridge = bridge
        do {
            let response = try await Task.detached { try bridge.call(request) }.value
            continuation.yield(.stdout(Data(base64Encoded: response.stdout) ?? Data()))
            continuation.yield(.stderr(Data(base64Encoded: response.stderr) ?? Data()))
            continuation.yield(.exit(code: response.exit))
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    func close() async { continuation.finish() }
}

@Suite("Windows 大設定檔(#789 故事 8)", .serialized)
struct LargeSettingsOverBridge {
    /// 所有測試共用一座橋(請求編號不能重複)。
    let bridge = Bridge.shared
    let settingsPath = ClaudePlanUsageHost.settingsPath

    var channel: WindowsHostChannel { WindowsHostChannel(BridgeChannel(bridge: bridge)) }

    func expectOK(_ response: BridgeResponse, _ label: String) {
        #expect(response.ok, "\(label):\(response.detail)")
    }

    @Test("設定檔安裝成功(52 KB 要分批),還原後與安裝前逐 byte 相同", arguments: [52_000, 10_000])
    func installAndRestore(size: Int) async throws {
        expectOK(try bridge.control("reset", size: size), "reset")
        let host = ClaudePlanUsageHost(channel: channel)
        try await host.install()
        expectOK(try bridge.control("check-installed"), "安裝後")
        try await host.restore()
        expectOK(try bridge.control("check-restored"), "還原後")
    }

    @Test("52 KB 設定檔:讀取後被改過 → changedSinceRead,沒覆蓋使用者修改、沒有留下安裝紀錄")
    func changedSinceReadWhileBatched() async throws {
        expectOK(try bridge.control("reset", size: 52_000), "reset")
        let write = ReversibleHostWrite(channel: channel, feature: ClaudePlanUsageHost.feature)
        let path = settingsPath
        let bridge = bridge
        do {
            try await write.install { inspection in
                let current = inspection.read[path]?.contents ?? Data()
                _ = try bridge.control("edit")
                return HostWritePlan(userFiles: [path: current + Data("\n".utf8)], ownFiles: ["marker": .init(Data("x".utf8))])
            }
            Issue.record("應該丟 changedSinceRead")
        } catch let error as HostFilesError {
            #expect(error == .changedSinceRead(path))
        }
        expectOK(try bridge.control("check-cas"), "CAS 之後")
    }

    @Test("單一檔案超過上限(200 KB):丟「設定檔太大」,主機完全沒被改動")
    func contentTooLarge() async throws {
        expectOK(try bridge.control("reset", size: 200_000), "reset")
        do {
            try await ClaudePlanUsageHost(channel: channel).install()
            Issue.record("應該丟 contentTooLarge")
        } catch let error as HostFilesError {
            #expect(error == .contentTooLarge)
        }
        expectOK(try bridge.control("check-restored"), "拒絕之後")
    }

    @Test("超過讀取上限(1.2 MB):安裝被拒絕，主機完全沒被改動")
    func unreadableBeyondReadLimit() async throws {
        expectOK(try bridge.control("reset", size: 1_200_000), "reset")
        do {
            try await ClaudePlanUsageHost(channel: channel).install()
            Issue.record("應該丟錯誤")
        } catch {
            print("1.2 MB 安裝丟出:\(error)")
        }
        expectOK(try bridge.control("check-restored"), "拒絕之後")
    }
}
