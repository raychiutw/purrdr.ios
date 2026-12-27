import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 連線測試、主機身分確認、herdr 版本檢查與儲存的共用流程(#340):新增主機引導與主機編輯頁共用，
/// 這裡不經編輯頁 model,直接餵一份連線草稿。
@MainActor
@Suite("主機連線流程")
struct HostConnectionFlowTests {
    static let fingerprint = HostEditorModelTests.fingerprint
    static let otherFingerprint = HostEditorModelTests.otherFingerprint
    static let endpoint = SSHEndpoint(host: "studio-mac", port: 22, username: "demo")

    /// 預設是 Tailscale SSH;`openSSH` 為 `true` 時是以密碼登入的 OpenSSH。
    static func sshDraft(pin: HostKeyFingerprint? = nil, openSSH: Bool = false) -> HostConnectionDraft {
        let settings = HostConfiguration.SSHSettings(endpoint: endpoint, herdr: HerdrInstallation(), hostKeyPin: pin)
        let authentication: HostConfiguration.OpenSSHAuthentication? = openSSH ? .password : nil
        return HostConnectionDraft(name: "Studio", connection: .ssh(SSHConnectionDraft(settings: settings, authentication: authentication)))
    }

    static func flow(store: MemoryHostStore = MemoryHostStore(), factory: ChannelFactory) -> HostConnectionFlow {
        HostConnectionFlow(store: store, credentials: HostCredentials(), hostService: HostServiceAccess.ungated(), makeChannel: factory.make)
    }

    @Test("OpenSSH 第一次連線停在主機身分確認;信任後以那把 key 為 pin 重測、通過後儲存帶 pin 與作業系統")
    func confirmsIdentityThenSaves() async throws {
        let store = MemoryHostStore()
        let healthy = await HostEditorModelTests.healthyHost()
        let factory = ChannelFactory(await HostEditorModelTests.unverifiedHost(), healthy)
        let flow = Self.flow(store: store, factory: factory)
        let draft = Self.sshDraft(openSSH: true)

        await flow.test(draft)
        #expect(flow.phase == .confirmHostKey(Self.fingerprint))
        #expect(!flow.canSave(draft))

        #expect(flow.trustPresentedHostKey(for: draft))
        let trusted = Self.sshDraft(pin: Self.fingerprint, openSSH: true)
        await flow.test(trusted)
        guard case .tested = flow.phase else { Issue.record("應該通過測試:\(flow.phase)"); return }
        #expect(factory.pins == [nil, Self.fingerprint])

        let saved = try #require(flow.save(trusted))
        #expect(saved.ssh?.hostKeyPin == Self.fingerprint)
        #expect(saved.operatingSystem == .macOS)
        #expect(store.hosts == [saved])
    }

    @Test("編輯已存的主機:儲存後保留這台主機的 Agent 設定(#477)")
    func editingKeepsAgentSettings() async throws {
        let store = MemoryHostStore()
        var existing = HostConfiguration(name: "Studio", endpoint: Self.endpoint)
        existing.enabledAgents = [.agy]
        store.hosts = [existing]
        let factory = ChannelFactory(await HostEditorModelTests.unverifiedHost(), await HostEditorModelTests.healthyHost())
        let flow = HostConnectionFlow(
            store: store, existing: existing, credentials: HostCredentials(), hostService: HostServiceAccess.ungated(), makeChannel: factory.make)
        await flow.test(Self.sshDraft())
        let saved = try #require(flow.save(Self.sshDraft(pin: Self.fingerprint)))
        #expect(saved.enabledAgents == [.agy])
        #expect(store.hosts.first?.enabledAgents == [.agy])
    }

    // MARK: - 需要重新確認的主機(#572)

    @Test("需要重新確認的 SSH 主機:不沿用已存的 pin;Tailscale SSH 也不自動記住出示的 key,停在確認，確認後存檔解除旗標")
    func reconfirmationIgnoresStoredPinAndClearsFlagOnSave() async throws {
        let store = MemoryHostStore()
        var existing = HostConfiguration(
            name: "Studio", endpoint: Self.endpoint, hostKeyPin: Self.otherFingerprint)
        existing = existing.settingNeedsReconfirmation(true, for: existing.currentConnectionID)
        store.hosts = [existing]
        let factory = ChannelFactory(await HostEditorModelTests.unverifiedHost(), await HostEditorModelTests.healthyHost())
        let flow = HostConnectionFlow(
            store: store, existing: existing, credentials: HostCredentials(), hostService: HostServiceAccess.ungated(), makeChannel: factory.make)

        #expect(flow.pin(for: Self.endpoint) == nil, "同步來的 pin 在確認前不算數")
        await flow.test(Self.sshDraft())

        #expect(flow.phase == .confirmHostKey(Self.fingerprint), "Tailscale SSH 也要使用者確認新指紋")
        #expect(factory.pins == [nil])
        #expect(flow.trustPresentedHostKey(for: Self.sshDraft()))
        let trusted = Self.sshDraft(pin: Self.fingerprint)
        await flow.test(trusted)
        let saved = try #require(flow.save(trusted))
        #expect(!saved.needsReconfirmation)
        #expect(store.hosts.first?.needsReconfirmation == false)
    }

    @Test("需要重新確認的 HTTPS 主機:不用已存的權杖測試;重新配對存檔後解除旗標，舊權杖不送到新位址撤銷")
    func reconfirmationDoesNotUseStoredToken() async throws {
        let tokens = InMemoryDeviceTokenStore()
        let address = try #require(HostServiceAddress("evil.example"))
        var existing = HostConfiguration(name: "Studio", hostService: address)
        existing = existing.settingNeedsReconfirmation(true, for: existing.currentConnectionID)
        try tokens.setDeviceToken("old-token", for: existing.id)
        let store = MemoryHostStore()
        store.hosts = [existing]
        let flow = HostConnectionFlow(
            store: store, existing: existing, credentials: HostCredentials(), hostService: HostServiceAccess.ungated(tokens: tokens),
            makeChannel: ChannelFactory().make)

        await flow.test(HostConnectionDraft(name: "Studio", connection: .https(address, pairingCode: nil)))

        guard case .failed = flow.phase else { Issue.record("沒有配對碼不該用舊權杖連線:\(flow.phase)"); return }
    }

    @Test("Tailscale SSH 第一次連線不問,自動記住出示的 key(仍 pin),重測通過後儲存帶 pin")
    func tailscaleRemembersFirstKeyWithoutAsking() async throws {
        let store = MemoryHostStore()
        let factory = ChannelFactory(await HostEditorModelTests.unverifiedHost(), await HostEditorModelTests.healthyHost())
        let flow = Self.flow(store: store, factory: factory)

        await flow.test(Self.sshDraft())

        guard case .tested = flow.phase else { Issue.record("不該停在確認:\(flow.phase)"); return }
        #expect(factory.pins == [nil, Self.fingerprint])
        let remembered = Self.sshDraft(pin: Self.fingerprint)
        let saved = try #require(flow.save(remembered))
        #expect(saved.ssh?.hostKeyPin == Self.fingerprint)
    }

    @Test("指紋變了就阻擋、不能信任新 key;兩種連線方式都一樣")
    func changedKeyBlocks() async throws {
        for openSSH in [false, true] {
            let changed = FakeHost()
            await changed.failConnection(with: SSHConnectionError.hostKeyChanged(presented: Self.otherFingerprint, pinned: Self.fingerprint))
            let factory = ChannelFactory(changed, await HostEditorModelTests.healthyHost())
            let flow = Self.flow(factory: factory)
            let draft = Self.sshDraft(pin: Self.fingerprint, openSSH: openSSH)

            #expect(!flow.trustPresentedHostKey(for: draft))
            await flow.test(draft)
            #expect(flow.phase == .hostKeyChanged(presented: Self.otherFingerprint, pinned: Self.fingerprint))
            #expect(!flow.canSave(draft))
            // 一鍵略過的路:信任出示的 key 後重測,不能成立。
            #expect(!flow.trustPresentedHostKey(for: draft), "指紋變了不能信任新 key")
            #expect(flow.accepted == nil)
            #expect(factory.pins == [Self.fingerprint], "不該以新 key 重測")
        }
    }

    @Test("改了草稿之後要重測才能儲存")
    func editingInvalidatesTest() async throws {
        let flow = Self.flow(factory: ChannelFactory(await HostEditorModelTests.healthyHost()))
        let draft = Self.sshDraft(pin: Self.fingerprint)
        await flow.test(draft)
        #expect(flow.canSave(draft))
        var edited = draft
        edited.name = "Other"
        #expect(!flow.canSave(edited))
        #expect(flow.save(edited) == nil)
        // 只改連線設定(例如 herdr session)、名稱不變，也要重測。
        guard case .ssh(var ssh) = draft.connection else { return }
        ssh.settings.herdr = HerdrInstallation(session: "work")
        let reconfigured = HostConnectionDraft(name: draft.name, connection: .ssh(ssh))
        #expect(!flow.canSave(reconfigured))
    }

    // MARK: - herdr 太舊時的更新(#1492):連線測試 → 需要時更新 → 重測,結果是明確的值

    static func oldHerdrHost(_ herdr: HerdrInstallation) async -> FakeHost {
        let old = FakeHost()
        await old.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await old.expect(HerdrCommand.version(herdr), reply: FakeReply(stdout: Data("herdr 0.9.3\n".utf8)))
        return old
    }

    @Test("herdr 太舊:更新後重測通過,結果是 updated")
    func ensureUpdatesOutdatedHerdr() async {
        let herdr = HerdrInstallation()
        let updater = FakeHost()
        await updater.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await updater.expect(HerdrCommand.update(herdr), reply: FakeReply(stdout: Data("installed 0.9.5\n".utf8)))
        let factory = ChannelFactory(await Self.oldHerdrHost(herdr), updater, await HostEditorModelTests.healthyHost())
        let flow = Self.flow(factory: factory)

        let result = await flow.ensureHerdrUpToDate(Self.sshDraft(pin: Self.fingerprint))

        #expect(result == .updated)
        #expect(await updater.executions.map(\.command) == [HerdrCommand.operatingSystem, HerdrCommand.update(herdr)])
    }

    @Test("herdr 已夠新:不更新,結果是 notNeeded")
    func ensureLeavesCurrentHerdrAlone() async {
        let factory = ChannelFactory(await HostEditorModelTests.healthyHost())
        let flow = Self.flow(factory: factory)

        let result = await flow.ensureHerdrUpToDate(Self.sshDraft(pin: Self.fingerprint))

        #expect(result == .notNeeded)
        #expect(factory.endpoints.count == 1)
    }

    @Test("Windows 沒有 live handoff:更新後不重測,結果是 restartRequired")
    func ensureAsksWindowsToRestart() async {
        let old = FakeHost()
        await old.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("MINGW64_NT-10.0-19045\n".utf8)))
        await old.expect(PowerShell.encodedCommand(HostEditorModelTests.windowsHerdrScript("'--version'")), reply: FakeReply(stdout: Data("herdr 0.9.3\n".utf8)))
        let updater = FakeHost()
        await updater.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("MINGW64_NT-10.0-19045\n".utf8)))
        await updater.expect(PowerShell.encodedCommand(HostEditorModelTests.windowsHerdrScript("'update'")), reply: FakeReply(stdout: Data("installed 0.9.5\n".utf8)))
        let factory = ChannelFactory(old, updater)
        let flow = Self.flow(factory: factory)

        let result = await flow.ensureHerdrUpToDate(Self.sshDraft(pin: Self.fingerprint))

        #expect(result == .restartRequired)
        #expect(factory.endpoints.count == 2, "重啟伺服器之前就重新測試了")
    }

    @Test("更新指令失敗:結果是 failed,帶可顯示的錯誤")
    func ensureReportsUpdateFailure() async {
        let herdr = HerdrInstallation()
        let updater = FakeHost()
        await updater.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await updater.expect(HerdrCommand.update(herdr), reply: FakeReply(stderr: Data("no space left\n".utf8), exitCode: 1))
        let factory = ChannelFactory(await Self.oldHerdrHost(herdr), updater)
        let flow = Self.flow(factory: factory)

        let result = await flow.ensureHerdrUpToDate(Self.sshDraft(pin: Self.fingerprint))

        guard case .failed(let error) = result else { Issue.record("預期 failed,實際 \(result)"); return }
        #expect(!error.text.isEmpty)
    }

    @Test("連線測試本身失敗:結果是 failed,不更新")
    func ensureReportsTestFailure() async {
        let flow = Self.flow(factory: ChannelFactory(FakeHost()))

        let result = await flow.ensureHerdrUpToDate(Self.sshDraft(pin: Self.fingerprint))

        guard case .failed = result else { Issue.record("預期 failed,實際 \(result)"); return }
    }
}

/// 「Purrdr 剛更新了 herdr」的通知:只有更新指令成功交接時才發。
@MainActor
@Suite("連線流程:更新 herdr 後通知")
struct HerdrUpdatedNoticeTests {
    @Test("更新成功才通知")
    func notifiesAfterHandoff() async {
        let herdr = HerdrInstallation()
        let updater = FakeHost()
        await updater.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await updater.expect(HerdrCommand.update(herdr), reply: FakeReply(stdout: Data("installed 0.9.5\n".utf8)))
        let factory = ChannelFactory(await HostConnectionFlowTests.oldHerdrHost(herdr), updater, await HostEditorModelTests.healthyHost())
        let flow = HostConnectionFlowTests.flow(factory: factory)
        var notices = 0
        flow.onHerdrUpdated = { notices += 1 }

        _ = await flow.ensureHerdrUpToDate(HostConnectionFlowTests.sshDraft(pin: HostConnectionFlowTests.fingerprint))

        #expect(notices == 1)
    }

    @Test("更新指令失敗不通知")
    func staysQuietOnFailure() async {
        let herdr = HerdrInstallation()
        let updater = FakeHost()
        await updater.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await updater.expect(HerdrCommand.update(herdr), reply: FakeReply(stderr: Data("no space left\n".utf8), exitCode: 1))
        let factory = ChannelFactory(await HostConnectionFlowTests.oldHerdrHost(herdr), updater)
        let flow = HostConnectionFlowTests.flow(factory: factory)
        var notices = 0
        flow.onHerdrUpdated = { notices += 1 }

        _ = await flow.ensureHerdrUpToDate(HostConnectionFlowTests.sshDraft(pin: HostConnectionFlowTests.fingerprint))

        #expect(notices == 0)
    }
}
