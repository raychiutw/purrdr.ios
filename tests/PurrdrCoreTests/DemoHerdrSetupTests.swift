import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機沒有 herdr 的情境(#1580):給 UI 測試與示範用,走正式的連線路徑。
@Suite("Demo 主機:herdr 準備")
struct DemoHerdrSetupTests {
    private static func connection(_ scenario: DemoHost.Scenario) -> HTTPSHostConnection {
        HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(scenario: scenario, sleep: { _ in })), deviceToken: { "demo-device-token" })
    }

    @Test("沒裝:安裝、啟動、就緒,之後讀得到 Agent")
    func installsAndStarts() async throws {
        let connection = Self.connection(.herdrMissing)
        await #expect(throws: HostServiceError.herdrUnavailable(.notInstalled)) { try await connection.readSnapshot() }

        #expect(try await connection.startHerdrSetup().state == .notReady(.notInstalled, .installing))
        #expect(try await connection.herdrSetupStatus().state == .notReady(.notRunning, .starting))
        #expect(try await connection.herdrSetupStatus().state == .ready)

        let snapshot = try await connection.readSnapshot()
        // 版本只在握手回報,握手時還沒裝,所以到下一次重新連線前不知道。
        #expect(snapshot.version == "")
        #expect(!snapshot.agents.isEmpty)
    }

    @Test("第一次下載不到,再試一次成功")
    func failsOnceThenSucceeds() async throws {
        let connection = Self.connection(.herdrSetupFails)
        _ = try await connection.startHerdrSetup()

        guard case .notReady(.notInstalled, .failed(.network, let detail)) = try await connection.herdrSetupStatus().state else {
            Issue.record("第一次應該失敗")
            return
        }
        #expect(detail?.contains("herdr.dev") == true)

        #expect(try await connection.startHerdrSetup().state == .notReady(.notInstalled, .installing))
        _ = try await connection.herdrSetupStatus()
        #expect(try await connection.herdrSetupStatus().state == .ready)
    }
}
