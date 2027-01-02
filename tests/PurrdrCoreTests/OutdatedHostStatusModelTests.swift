import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import Testing

/// 主機服務頁:低於最低版本的主機看得到版本、可以更新、看得到進度與結果(三種連線)。
@MainActor
@Suite("主機頁：更新太舊的主機")
struct OutdatedHostStatusModelTests {
    nonisolated static func status(
        installed: String, latest: String = "0.30.1", lastUpdate: String? = nil, rolledBack: String? = nil
    ) -> String {
        var fields = [
            #""type":"host_service.status.result""#, #""installed_version":"\#(installed)""#, #""latest_version":"\#(latest)""#,
            #""update_available":\#(installed != latest)"#, #""auto_update":false"#, #""channel":"stable""#,
        ]
        if let lastUpdate { fields.append(#""last_update":{"checked_at":"2027-01-02T09:00:00Z","result":"\#(lastUpdate)"}"#) }
        if let rolledBack { fields.append(#""rolled_back":"\#(rolledBack)""#) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    /// 每次等待時呼叫 `onSleep`,模擬主機服務在這段時間重啟或退回。
    private static func model(
        _ connection: HTTPSHostConnection, onSleep: @escaping @Sendable () -> Void = {}, onUpdated: @escaping @MainActor (String) async -> Void = { _ in }
    ) -> HostServiceStatusModel {
        HostServiceStatusModel(
            connection: connection, appEnvironment: .beta, sleep: { _ in onSleep() }, restartPollInterval: .seconds(3), restartLimit: .seconds(9),
            onUpdated: onUpdated)
    }

    @Test("低於最低版本:看得到版本、可以更新,但不能改自動更新與頻道", arguments: ["0.19.0", "0.29.1"])
    func outdatedHostOffersOnlyUpdate(version: String) async throws {
        let service = try await OutdatedHostUpdateTests.service(version)
        service.update { $0.features = ["conversation_channel", "update_channel"] }
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(.https, to: service)
        let model = Self.model(connected.connection)

        await model.refresh()
        await model.setAutoUpdate(true)
        await connected.finish()

        guard case .outdated(let status) = model.content else { Issue.record("應是可更新的舊主機:\(model.content)"); return }
        #expect(status.installedVersion == version)
        #expect(status.latestVersion == "0.30.1")
        #expect(model.canUpdate)
        #expect(!model.needsManualUpdate)
        #expect(!model.canChangeSettings)
        #expect(model.channelRow == nil)
        #expect(service.messages(ofType: "host_service.set_auto_update").isEmpty)
    }

    @Test("沒有聊天通道能力的舊主機(0.19.0 以前)也一樣可以更新")
    func outdatedHostWithoutCapabilityStillUpdates() async throws {
        let service = try await OutdatedHostUpdateTests.service("0.19.0")
        service.update { $0.features = ["agent_requests"] }
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(.https, to: service)
        let model = Self.model(connected.connection)

        await model.refresh()
        await connected.finish()

        guard case .outdated = model.content else { Issue.record("應是可更新的舊主機:\(model.content)"); return }
        #expect(model.canUpdate)
    }

    @Test("剛好是最低版本:照常顯示,不是太舊")
    func minimumVersionIsNotOutdated() async throws {
        let service = try await OutdatedHostUpdateTests.service("0.30.0")
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(.https, to: service)
        let model = Self.model(connected.connection)

        await model.refresh()
        await connected.finish()

        guard case .loaded = model.content else { Issue.record("應照常顯示:\(model.content)"); return }
        #expect(model.canChangeSettings)
        #expect(!model.needsManualUpdate)
    }

    @Test("不能在頁面上更新時要直接看到手動步驟:沒有管理指令的版本,以及主機查不到最新版", arguments: ["0.6.0", "0.29.1"])
    func manualUpdateWhenNotOffered(version: String) async throws {
        let service = try await OutdatedHostUpdateTests.service(version)
        service.update {
            $0.hostServiceStatusReply =
                #"{"type":"host_service.status.result","installed_version":"\#(version)","latest_error":"offline","update_available":false,"auto_update":false}"#
        }
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(.https, to: service)
        let model = Self.model(connected.connection)

        await model.refresh()
        await connected.finish()

        #expect(!model.canUpdate)
        #expect(model.needsManualUpdate)
    }

    @Test("更新成功:重新連線、恢復正常使用,並通知一次", arguments: OutdatedHostUpdateTests.Route.allCases)
    func updateSucceedsAndResumes(route: OutdatedHostUpdateTests.Route) async throws {
        let service = try await OutdatedHostUpdateTests.service("0.29.1")
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(route, to: service)
        let updated = UpdatedVersions()
        let model = Self.model(connected.connection, onSleep: {
            service.update {
                $0.hostServiceVersion = "0.30.1"
                $0.hostServiceStatusReply = Self.status(installed: "0.30.1", lastUpdate: "updated 0.29.1 -> 0.30.1")
            }
        }, onUpdated: { updated.versions.append($0) })

        await model.refresh()
        await model.updateNow()
        let agents = try? await HerdrClient(connection: connected.connection).snapshot().agents
        await connected.finish()

        #expect(service.messages(ofType: "host_service.update").count == 1)
        #expect(model.update == .succeeded(version: "0.30.1"))
        guard case .loaded(let status) = model.content else { Issue.record("更新後應照常顯示:\(model.content)"); return }
        #expect(status.installedVersion == "0.30.1")
        #expect(updated.versions == ["0.30.1"])
        #expect(agents?.isEmpty == false, "更新後同一條連線要能正常使用")
    }

    @Test("新版起不來:顯示已退回原版本,可以再試,不當成更新成功", arguments: OutdatedHostUpdateTests.Route.allCases)
    func updateRollsBack(route: OutdatedHostUpdateTests.Route) async throws {
        let service = try await OutdatedHostUpdateTests.service("0.29.1")
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(route, to: service)
        let updated = UpdatedVersions()
        let model = Self.model(connected.connection, onSleep: {
            service.update {
                $0.hostServiceStatusReply = Self.status(
                    installed: "0.29.1", lastUpdate: "update failed: 0.29.1 was put back", rolledBack: "0.30.1")
            }
        }, onUpdated: { updated.versions.append($0) })

        await model.refresh()
        await model.updateNow()
        await connected.finish()

        #expect(model.update == .rolledBack(version: "0.30.1", runningVersion: "0.29.1"))
        guard case .outdated(let status) = model.content else { Issue.record("退回後仍是太舊的主機:\(model.content)"); return }
        #expect(status.rolledBack == "0.30.1")
        #expect(model.canUpdate)
        #expect(updated.versions.isEmpty)
    }

    @Test("主機啟動不了更新:顯示失敗,可以再試", arguments: OutdatedHostUpdateTests.Route.allCases)
    func updateFailsToStart(route: OutdatedHostUpdateTests.Route) async throws {
        let service = try await OutdatedHostUpdateTests.service("0.29.1")
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(route, to: service)
        let model = Self.model(connected.connection)

        await model.refresh()
        service.update { $0.hostServiceErrorCode = "update_failed" }
        await model.updateNow()
        await connected.finish()

        guard case .failed = model.update else { Issue.record("應顯示失敗:\(model.update)"); return }
        #expect(model.canUpdate)
    }

    @Test("時間內無法確認,之後重新整理讀到新版:補上成功並通知")
    func lateSuccessAlsoResumes() async throws {
        let service = try await OutdatedHostUpdateTests.service("0.29.1")
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(.https, to: service)
        let updated = UpdatedVersions()
        let model = Self.model(connected.connection, onUpdated: { updated.versions.append($0) })
        await model.refresh()
        await model.updateNow()
        #expect(model.update == .unconfirmed(to: "0.30.1"))
        #expect(updated.versions.isEmpty)

        service.update {
            $0.hostServiceVersion = "0.30.1"
            $0.hostServiceStatusReply = Self.status(installed: "0.30.1")
        }
        await connected.connection.disconnect()
        await model.refresh()
        await connected.finish()

        #expect(model.update == .succeeded(version: "0.30.1"))
        #expect(updated.versions == ["0.30.1"])
    }

    @Test("唯讀裝置:看得到太舊,但不能更新、不送出")
    func readOnlyDevice() async throws {
        let service = try await OutdatedHostUpdateTests.service("0.29.1")
        service.update { $0.readOnlyTokens = ["token-ok"] }
        defer { Task { await service.stop() } }
        let connected = try await OutdatedHostUpdateTests.connect(.https, to: service)
        let model = Self.model(connected.connection)

        await model.refresh()
        await model.updateNow()
        await connected.finish()

        guard case .outdated = model.content else { Issue.record("應看得到太舊:\(model.content)"); return }
        #expect(model.isReadOnly)
        #expect(!model.canUpdate)
        #expect(model.needsManualUpdate, "這支裝置不能更新,要直接看到手動步驟")
        #expect(service.messages(ofType: "host_service.update").isEmpty)
    }
}

/// 記下通知過的新版本。
@MainActor
private final class UpdatedVersions { var versions: [String] = [] }
