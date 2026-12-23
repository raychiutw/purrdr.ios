import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// herdr 版本:握手是初值,之後由 `agents.list` 的回覆更新(purrdr.host#472)。SSH 橋接、中繼與 HTTPS 共用。
@Suite("herdr 版本:跟著 Agent 列表更新")
struct HTTPSHerdrVersionTests {
    /// 握手回 `welcome` 的版本,`agents.list` 回 `listed` 的版本(`nil` 是這次沒帶)。
    private final class Host: Sendable {
        let service: InMemoryHostService
        let listed: Mutex<String?>

        init(welcome: String = "0.9.4", listed: String? = nil) {
            let box = Mutex<Host?>(nil)
            service = InMemoryHostService(herdrVersion: welcome) { message in
                guard case .agentsList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
                let version = box.withLock { $0 }?.listed.withLock { $0 }
                return [.agentsListResult(.init(
                    requestId: request.requestId, workspaces: [], agents: [],
                    herdr: version.map { .init(version: $0, protocol: 22, capabilities: []) }))]
            }
            self.listed = Mutex(listed)
            box.withLock { $0 = self }
        }

        func list(_ version: String?) {
            listed.withLock { $0 = version }
        }
    }

    @Test("回覆帶版本就取代握手的版本,不重撥")
    func listReplacesWelcome() async throws {
        let host = Host(welcome: "0.9.4")
        let connection = host.service.connection()
        #expect(try await connection.herdrVersion() == "0.9.4")

        host.list("0.9.5")
        #expect(try await connection.readSnapshot().version == "0.9.5")
        #expect(try await connection.herdrVersion() == "0.9.5")
        #expect(host.service.openCount == 1)
    }

    @Test("回覆沒帶版本(舊主機、這次沒問到)或是空字串:保留已知的值", arguments: [nil, ""])
    func missingKeepsKnown(_ missing: String?) async throws {
        let host = Host(welcome: "0.9.4", listed: "0.9.5")
        let connection = host.service.connection()
        _ = try await connection.readSnapshot()

        host.list(missing)

        #expect(try await connection.readSnapshot().version == "0.9.5")
        #expect(try await connection.herdrVersion() == "0.9.5")
    }

    @Test("握手時 herdr 還沒好、後來裝好:下一份清單就有版本")
    func versionAfterSetup() async throws {
        let host = Host()
        host.service.setHerdrState(.notInstalled)
        let connection = host.service.connection()
        _ = try await connection.hostServiceInfo()

        host.service.setHerdrState(.ready)
        host.list("0.9.5")

        #expect(try await connection.readSnapshot().version == "0.9.5")
        #expect(host.service.openCount == 1)
    }

    @Test("連得上、清單讀得到但版本還不知道:問版本時讀一次清單")
    func asksListWhenUnknown() async throws {
        let host = Host()
        host.service.setHerdrState(.notRunning)
        let connection = host.service.connection()
        _ = try await connection.hostServiceInfo()
        host.list("0.9.5")

        #expect(try await connection.herdrVersion() == "0.9.5")
    }

    @Test("重新連線以新的握手為準,不沿用上一條連線的版本")
    func reconnectStartsFromWelcome() async throws {
        let host = Host(welcome: "0.9.4", listed: "0.9.5")
        let connection = host.service.connection()
        _ = try await connection.readSnapshot()

        await connection.disconnect()

        #expect(try await connection.herdrVersion() == "0.9.4")
    }
}
