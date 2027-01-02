import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// 低於最低版本的主機:主機服務頁的手動更新說明,以及從 app 更新成功後恢復使用。
@MainActor
@Suite("太舊的主機：手動更新說明與更新後恢復")
struct OutdatedHostInstructionsTests {
    /// 三台 HTTPS 主機都回報 `version`;另有一台 SSH 主機(`HostServiceUpdateTests.hosts()`)。
    static func model(version: String, latest: String?) async -> HostsModel {
        let (store, tokens) = HostServiceUpdateTests.hosts()
        let model = HostServiceUpdateTests.model(
            latest: latest, store: store, tokens: tokens,
            connections: await HostServiceUpdateTests.connections(reporting: [version, version, version]),
            dismissals: InMemoryHostServiceUpdateStore())
        model.load()
        await model.checkHostServiceVersions()
        return model
    }

    static func id(_ name: String, in model: HostsModel) throws -> UUID { try #require(model.hosts.first { $0.name == name }).id }

    static func outdated(_ version: String) -> HostServiceStatusModel.Content {
        .outdated(HostServiceUpdateStatus(installedVersion: version, updateAvailable: false, autoUpdate: true))
    }

    @Test("不能從 app 更新的舊版本:取不到最新版也給手動指令,依版本是重跑安裝或 update", arguments: [
        ("0.4.1", HostServiceUpdates.posixInstallCommand), ("0.6.0", HostServiceUpdates.posixUpdateCommand),
    ])
    func manualInstructionsWithoutLatest(version: String, posix: String) async throws {
        let model = await Self.model(version: version, latest: nil)
        let instructions = try #require(model.hostServiceUpdateInstructions(
            for: try Self.id("A Older", in: model), content: .needsNewerHostService(installedVersion: version)))

        #expect(instructions.version == "0.30.0")
        #expect(instructions.commands.posix == posix)
        #expect(instructions.isRequired)
    }

    @Test("低於最低版本時,關掉提醒也還看得到手動指令")
    func requiredInstructionsSurviveDismissal() async throws {
        let model = await Self.model(version: "0.29.1", latest: "0.30.1")
        let id = try Self.id("A Older", in: model)
        #expect(model.hostServiceUpdateInstructions(for: id, content: Self.outdated("0.29.1"))?.version == "0.30.1")

        model.dismissHostServiceUpdate(for: id)

        let instructions = try #require(model.hostServiceUpdateInstructions(for: id, content: Self.outdated("0.29.1")))
        #expect(instructions.isRequired)
        #expect(instructions.commands == HostServiceUpdates.commands(installed: "0.29.1"))
    }

    @Test("達到最低版本:有新版才給說明,可以不再提醒;沒有新版就沒有")
    func optionalInstructions() async throws {
        let status = HostServiceUpdateStatus(installedVersion: "0.30.0", updateAvailable: true, autoUpdate: true)
        let newer = await Self.model(version: "0.30.0", latest: "0.30.1")
        let offered = try #require(newer.hostServiceUpdateInstructions(for: try Self.id("A Older", in: newer), content: .loaded(status)))
        #expect(offered.version == "0.30.1")
        #expect(!offered.isRequired)

        let current = await Self.model(version: "0.30.0", latest: "0.30.0")
        #expect(current.hostServiceUpdateInstructions(for: try Self.id("A Older", in: current), content: .loaded(status)) == nil)
    }

    @Test("SSH 主機走 app 內安裝流程,不叫人貼指令")
    func sshHostHasNoManualInstructions() async throws {
        let model = await Self.model(version: "0.29.1", latest: "0.30.1")
        #expect(model.hostServiceUpdateInstructions(for: try Self.id("D SSH", in: model), content: Self.outdated("0.29.1")) == nil)
    }

    @Test("從 app 更新成功:這台主機立刻算夠新,更新提示消失")
    func hostIsUsableAfterUpdate() async throws {
        let model = await Self.model(version: "0.29.1", latest: "0.30.1")
        let id = try Self.id("A Older", in: model)
        #expect(!model.supportsNewChatInWorkspace(.host(id)))

        await model.hostServiceDidUpdate(id, to: "0.30.1")

        let row = try #require(model.rows.first { $0.id == id })
        #expect(row.hostServiceVersion == "0.30.1")
        #expect(row.hostServiceUpdate == nil)
        #expect(model.supportsNewChatInWorkspace(.host(id)))
    }
}
