import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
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
        /// `true` 時 `agents.list` 回 `herdr_unavailable`。
        let unavailable = Mutex(false)

        init(welcome: String = "0.9.4", listed: String? = nil) {
            let box = Mutex<Host?>(nil)
            service = InMemoryHostService(herdrVersion: welcome, features: ["herdr_setup"]) { message in
                if case .herdrSetupStatus(let request) = message {
                    return [.herdrSetupStatusResult(.init(requestId: request.requestId, phase: .done, herdrState: .ready))]
                }
                guard case .agentsList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
                if box.withLock({ $0 })?.unavailable.withLock({ $0 }) == true {
                    return [.errorMessage(.init(requestId: request.requestId, code: .herdrUnavailable, message: "no herdr", herdrState: .notRunning))]
                }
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

    @Test("清單也沒帶版本(舊版主機服務):只讀一次,不是每次問版本都讀")
    func asksListOnlyOnce() async throws {
        let host = Host()
        host.service.setHerdrState(.notRunning)
        let connection = host.service.connection()
        _ = try await connection.hostServiceInfo()
        host.service.setHerdrState(.ready)

        #expect(try await connection.herdrVersion() == "")
        #expect(try await connection.herdrVersion() == "")

        #expect(host.service.requests(of: "agents.list").count == 1)
    }

    @Test("herdr 之後又變成沒好、再好起來:版本仍不知道時再讀一次清單")
    func asksAgainAfterBecomingUnready() async throws {
        let host = Host()
        host.service.setHerdrState(.notRunning)
        let connection = host.service.connection()
        _ = try await connection.hostServiceInfo()
        host.service.setHerdrState(.ready)
        #expect(try await connection.herdrVersion() == "")

        host.unavailable.withLock { $0 = true }
        await #expect(throws: HostServiceError.herdrUnavailable(.notRunning)) { try await connection.readSnapshot() }
        host.unavailable.withLock { $0 = false }
        _ = try await connection.herdrSetupStatus()
        host.list("0.9.5")

        #expect(try await connection.herdrVersion() == "0.9.5")
    }

    @Test("重新握手時 herdr 沒好:不沿用上一條連線的版本")
    func reconnectUnreadyForgetsVersion() async throws {
        let host = Host(welcome: "0.9.4", listed: "0.9.5")
        let connection = host.service.connection()
        _ = try await connection.readSnapshot()

        await connection.disconnect()
        host.service.setHerdrState(.notRunning)
        host.list(nil)

        #expect(try await connection.readSnapshot().version == "")
    }

    @Test("重新連線以新的握手為準,不沿用上一條連線的版本")
    func reconnectStartsFromWelcome() async throws {
        let host = Host(welcome: "0.9.4", listed: "0.9.5")
        let connection = host.service.connection()
        _ = try await connection.readSnapshot()

        await connection.disconnect()

        #expect(try await connection.herdrVersion() == "0.9.4")
    }

    /// 回覆回來之後、寫入狀態之前重新握手:直接以舊連線呼叫寫入端,順序由這裡指定。
    @Test("晚到的舊連線回覆不蓋掉新握手的版本與就緒度", arguments: [false, true])
    func staleRepliesAreIgnored(newHandshakeUnready: Bool) async throws {
        let host = Host(welcome: "0.9.5")
        let connection = host.service.connection()
        let old = try await connection.liveSession()
        await connection.disconnect()
        if newHandshakeUnready { host.service.setHerdrState(.notRunning) }
        _ = try await connection.hostServiceInfo()
        let version = await connection.knownHerdrVersion
        let readiness = await connection.herdrReadiness

        await connection.noteHerdrList(.init(version: "0.1.0", protocol: 1, capabilities: []), from: old)
        await connection.noteHerdr(newHandshakeUnready ? nil : .notRunning, from: old)

        #expect(await connection.knownHerdrVersion == version)
        #expect(await connection.herdrReadiness == readiness)
    }

    @Test("併發呼叫 herdrVersion() 共用同一次清單讀取")
    func concurrentVersionReadsShareOne() async throws {
        let host = Host(welcome: "")
        host.list("0.9.6")
        host.service.hold("agents.list")
        let connection = host.service.connection()

        async let first = connection.herdrVersion()
        async let second = connection.herdrVersion()
        #expect(await pollUntil { await connection.herdrVersionCallers == 2 })
        #expect(await pollUntil { host.service.heldCount == 1 })
        host.service.releaseHeld()

        let versions = try await (first, second)
        #expect(versions == ("0.9.6", "0.9.6"))
        #expect(host.service.requests(of: "agents.list").count == 1)
    }
}
