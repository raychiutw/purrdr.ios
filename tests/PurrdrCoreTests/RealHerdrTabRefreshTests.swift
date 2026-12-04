import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 本機診斷(聊天列表不重整):真主機服務 + 本機真 herdr 的具名 session,app 的 HTTPS 連線與主機更新來源。
/// 在主機上開一個 Tab、再關掉,列表(主機更新來源的快照)要跟著出現與消失;各種中斷之後也一樣。
/// 每個情境跑兩次:有訂閱期間的定期重讀(#810,0.56.0 起)與沒有(停掉計時,等同 0.55.3 只靠事件)。
/// 需要 `PURRDR_HOST_SERVICE_BINARY` 與 `PURRDR_E2E_HERDR_SESSION`(先在 tmux 裡 `herdr session attach <名稱>` 開好,
/// tmux session 名稱同 herdr session;herdr 重啟情境會重開它);CI 不設、略過。
@MainActor
@Suite("本機真 herdr:遠端開關 Tab,列表跟上", .serialized, .timeLimit(.minutes(2)))
struct RealHerdrTabRefreshTests {
    enum Disruption: String, CaseIterable, Sendable {
        /// 沒有中斷。
        case none
        /// 主機服務重啟(WSS 斷線,app 重連後重訂)。
        case hostServiceRestart
        /// app 這端斷線(網路切換、keepalive 逾時後丟掉連線)。
        case appDisconnect
        /// 進背景:即時更新停掉,期間主機開了 Tab,回前景再開始。
        case background
        /// herdr 伺服器重啟(主機服務的 herdr 訂閱結束)。
        case herdrRestart
    }

    @Test(
        "遠端開關 Tab 後列表跟上(中斷情境 × 定期重讀開關)",
        .enabled(if: RealHostService.isRealHerdrAvailable),
        arguments: Disruption.allCases, [true, false])
    func remoteTabCreateAndCloseReachTheList(disruption: Disruption, periodicResync: Bool) async throws {
        let session = try #require(RealHostService.realHerdrSession)
        let host = try await RealHostService.start()
        let device = try await host.pairDevice()
        let connection = host.connection(token: device.deviceToken)
        // 停掉定期重讀:計時永遠不到(等同 0.55.3)。
        let never: Sleep = { _ in try await Task.sleep(for: .seconds(3_600)) }
        let updates = periodicResync
            ? HostUpdates(client: HerdrClient(connection: connection))
            : HostUpdates(client: HerdrClient(connection: connection), resyncSleep: never)
        updates.subscribesToLayout = true
        var run = Task { await updates.run() }
        defer {
            run.cancel()
            Task { await connection.disconnect(); await host.shutdown() }
        }
        let label = "\(disruption.rawValue) 定期重讀=\(periodicResync)"

        try await Self.wait("\(label) 訂閱並對帳") { updates.isSubscribed && updates.snapshot != nil }

        switch disruption {
        case .none:
            break
        case .hostServiceRestart:
            try await host.restartService()
            try await Self.wait("\(label) 重連並重訂", timeout: .seconds(40)) { updates.isSubscribed }
        case .appDisconnect:
            await connection.disconnect()
            // 斷線後串流結束、退避重連;等重新訂閱好。
            try await Task.sleep(for: .milliseconds(300))
            try await Self.wait("\(label) 重連並重訂", timeout: .seconds(40)) { updates.isSubscribed }
        case .background:
            run.cancel()
            await run.value
        case .herdrRestart:
            try Self.restartHerdr(session)
            try await Task.sleep(for: .milliseconds(500))
            try await Self.wait("\(label) 重連並重訂", timeout: .seconds(60)) { updates.isSubscribed }
        }

        let tabID = try Self.herdr(session, "tab", "create")
        defer { _ = try? Self.herdr(session, "tab", "close", tabID) }

        if disruption == .background {
            try await Task.sleep(for: .milliseconds(500))
            #expect(updates.snapshot?.tabs.contains { $0.id == tabID } == false, "背景中不該讀快照")
            run = Task { await updates.run() }
        }
        try await Self.wait("\(label) 新 Tab \(tabID) 出現在列表") {
            updates.snapshot?.tabs.contains { $0.id == tabID } == true
        }

        _ = try Self.herdr(session, "tab", "close", tabID)
        try await Self.wait("\(label) 關掉的 Tab \(tabID) 從列表消失") {
            updates.snapshot?.tabs.contains { $0.id == tabID } == false
        }
    }

    /// 執行 `herdr --session <session> …`;`tab create` 回新 Tab 的 id,其他回空字串。
    private static func herdr(_ session: String, _ arguments: String...) throws -> String {
        let data = try run("/opt/homebrew/bin/herdr", ["--session", session] + arguments)
        guard arguments.first == "tab", arguments.dropFirst().first == "create" else { return "" }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = json?["result"] as? [String: Any]
        let tab = (result?["tab"] as? [String: Any]) ?? (result?["root_pane"] as? [String: Any])
        return try #require(tab?["tab_id"] as? String, "tab create 的回應沒有 tab_id:\(String(decoding: data, as: UTF8.self))")
    }

    /// 停掉 herdr 伺服器,在同名 tmux session 裡重新 attach(啟動伺服器),等 socket 回來。
    private static func restartHerdr(_ session: String) throws {
        _ = try run("/opt/homebrew/bin/herdr", ["session", "stop", session])
        _ = try? run("/opt/homebrew/bin/tmux", ["kill-session", "-t", session])
        _ = try run("/opt/homebrew/bin/tmux", [
            "new-session", "-d", "-s", session, "-x", "200", "-y", "50",
            "env -u HERDR_ENV -u HERDR_SOCKET_PATH -u HERDR_PANE_ID herdr session attach \(session); sleep 3600",
        ])
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if (try? run("/opt/homebrew/bin/herdr", ["--session", session, "tab", "list"]))?.isEmpty == false { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        Issue.record("herdr 重啟後 15 秒內沒回來")
    }

    private static func run(_ executable: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }

    private static func wait(_ what: String, timeout: Duration = .seconds(10), _ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("等不到:\(what)")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
