import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 移除主機服務(#885、spec #752 故事 26):主機頁的入口、確認文字、刪除主機時的選項,以及移除後可重新安裝。
@MainActor
@Suite("移除主機服務")
struct HostServiceRemovalTests {
    static let loaded = HostServiceStatusModel.Content.loaded(
        HostServiceUpdateStatus(installedVersion: "0.19.0", updateAvailable: false, autoUpdate: true))
    static let failed = HostServiceStatusModel.Content.failed(DisplayedError(error: HostServiceError.connectionLost))

    // MARK: - 入口

    @Test("SSH 主機(有安裝器)已裝好或讀取失敗:可以移除;太舊也可以")
    func offeredWhenInstalledOrBroken() {
        for content in [Self.loaded, Self.failed, .needsNewerHostService(installedVersion: "0.10.0"), .outdated(HostServiceUpdateStatus(installedVersion: "0.29.1", updateAvailable: true, autoUpdate: true))] {
            #expect(HostServiceRemoval.offer(content: content, hasInstaller: true, isReadOnly: false) == .available)
        }
    }

    @Test("沒有安裝器(HTTPS、Demo)一律隱藏入口")
    func hiddenWithoutInstaller() {
        for content in [Self.loaded, Self.failed] {
            #expect(HostServiceRemoval.offer(content: content, hasInstaller: false, isReadOnly: false) == .hidden)
        }
    }

    @Test("讀取中、沒裝、不是安裝版:沒有東西可移除")
    func hiddenWhenNothingToRemove() {
        for content in [HostServiceStatusModel.Content.loading, .notInstalled, .notInstalledCopy] {
            #expect(HostServiceRemoval.offer(content: content, hasInstaller: true, isReadOnly: false) == .hidden)
        }
    }

    @Test("唯讀裝置:入口顯示但停用")
    func readOnlyIsDisabled() {
        #expect(HostServiceRemoval.offer(content: Self.loaded, hasInstaller: true, isReadOnly: true) == .readOnly)
    }

    @Test("確認文字:說明移除後這台主機在 app 無法使用、可重新安裝;有 Agent 工作中先告知")
    func confirmationMessage() {
        let idle = HostServiceRemoval.message(workingAgents: 0)
        #expect(idle.contains("reinstall"))
        #expect(!idle.contains("working"))
        let busy = HostServiceRemoval.message(workingAgents: 3)
        #expect(busy.contains("3"))
        #expect(busy.contains(idle))
    }

    // MARK: - 移除與重新安裝

    @Test("移除:對主機送還原指令,完成後是 removed")
    func removeRunsUninstall() async {
        let host = HostServiceInstallModelTests.Host { _ in .init() }
        let model = HostServiceRemovalModel(installer: HostServiceInstaller(execute: { host.execute($0) }))

        await model.remove()

        #expect(host.commands == [HostServiceCommand.uninstall])
        #expect(model.phase == .removed)
    }

    @Test("移除失敗:停在 failed 並留下原因,可再試")
    func removeFailureIsReported() async {
        let host = HostServiceInstallModelTests.Host { _ in .init(stderr: "boom", exitCode: 1) }
        let model = HostServiceRemovalModel(installer: HostServiceInstaller(execute: { host.execute($0) }))

        await model.remove()

        guard case .failed = model.phase else {
            Issue.record("應該失敗:\(model.phase)")
            return
        }
        await model.remove()
        #expect(host.commands.count == 2)
    }

    @Test("移除後再安裝可成功:同一台主機先移除、再檢查、同意、安裝")
    func reinstallAfterRemoval() async {
        let installed = Locked(true)
        let host = HostServiceInstallModelTests.Host { command in
            if command == HostServiceCommand.uninstall {
                installed.value = false
                return .init()
            }
            if command == HostServiceCommand.version {
                return installed.value ? .init(stdout: "installed: 0.19.0\n") : .init(stderr: "command not found", exitCode: 127)
            }
            installed.value = true
            return .init(stdout: HostServiceInstallModelTests.installSucceeded)
        }
        let installer = HostServiceInstaller(execute: { host.execute($0) })
        let removal = HostServiceRemovalModel(installer: installer)
        await removal.remove()
        #expect(removal.phase == .removed)

        let install = HostServiceInstallModel(installer: installer)
        await install.check()
        #expect(install.phase == .needsConsent)
        await install.agree()
        #expect(install.isReady)
    }

    // MARK: - 刪除主機的選項

    static func model(_ real: FakeHost, hosts: [HostConfiguration]) -> (HostsModel, MemoryHostStore) {
        let store = MemoryHostStore()
        store.hosts = hosts
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory(real).make)
        model.load()
        return (model, store)
    }

    @Test("刪除主機並勾選移除:主機上收到還原指令,app 內設定也刪掉")
    func deleteWithRemovalUninstalls() async throws {
        let real = FakeHost()
        await real.expect(HostServiceCommand.uninstall, reply: FakeReply())
        let (model, store) = Self.model(real, hosts: [HostsModelTests.studio])

        let outcome = try await model.delete(HostsModelTests.studio.id, removingHostService: true)

        #expect(outcome == .removed(hostServiceRemoved: true))
        #expect(await real.executions.map(\.command).contains(HostServiceCommand.uninstall))
        #expect(store.hosts.isEmpty)
    }

    @Test("刪除主機不勾選:主機上不跑還原指令")
    func deleteWithoutRemovalLeavesHost() async throws {
        let real = FakeHost()
        let (model, store) = Self.model(real, hosts: [HostsModelTests.studio])

        let outcome = try await model.delete(HostsModelTests.studio.id)

        #expect(outcome == .removed(hostServiceRemoved: false))
        #expect(!(await real.executions.map(\.command).contains(HostServiceCommand.uninstall)))
        #expect(store.hosts.isEmpty)
    }

    @Test("勾選移除但主機連不上:仍刪除 app 內設定,結果說明主機服務沒有移除")
    func deleteWhenUnreachableStillDeletesLocally() async throws {
        let real = FakeHost()  // 沒有預期指令:還原指令丟錯,等於主機沒回應
        let (model, store) = Self.model(real, hosts: [HostsModelTests.studio])

        let outcome = try await model.delete(HostsModelTests.studio.id, removingHostService: true)

        #expect(outcome == .hostServiceKept)
        #expect(outcome.hostServiceLeftBehind)
        #expect(store.hosts.isEmpty)
    }

    @Test("HTTPS 主機沒有通道可移除:勾選也只刪 app 內設定")
    func deleteHTTPSHostKeepsService() async throws {
        let (model, store) = Self.model(FakeHost(), hosts: [HostsModelTests.httpsStudio])
        #expect(!model.offersHostServiceRemoval(for: HostsModelTests.httpsStudio.id))

        let outcome = try await model.delete(HostsModelTests.httpsStudio.id, removingHostService: true)

        #expect(outcome == .removed(hostServiceRemoved: false))
        #expect(!outcome.hostServiceLeftBehind)
        #expect(store.hosts.isEmpty)
    }
}

final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
