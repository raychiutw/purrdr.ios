import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導(#341):一頁一件事的狀態機。這裡只驗外部行為——下一步是什麼、顯示哪些指令、完成時存了什麼主機設定。
@MainActor
@Suite("新增主機引導")
struct AddHostGuideModelTests {
    static let fingerprint = HostEditorModelTests.fingerprint

    static func model(store: MemoryHostStore = MemoryHostStore(), factory: ChannelFactory = ChannelFactory()) -> AddHostGuideModel {
        AddHostGuideModel(store: store, makeChannel: factory.make)
    }

    /// 走到「開啟 SSH」那一步(Tailscale SSH)。
    static func atEnable(_ model: AddHostGuideModel, system: HostOperatingSystem = .macOS) {
        model.choose(system)
        model.choose(.ssh)
        model.choose(.tailscale)
    }

    /// 走到填主機的那一步並填好。
    static func atDetails(_ model: AddHostGuideModel, address: String = "studio-mac", username: String = "ray") {
        atEnable(model)
        model.advance()
        model.address = address
        model.username = username
    }

    @Test("herdr 太舊的 SSH 主機:測試後仍能儲存")
    func tooOldHerdrCanBeSaved() async throws {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await host.expect(HerdrCommand.version(HerdrInstallation()), reply: FakeReply(stdout: Data("herdr 0.9.0\n".utf8)))
        let store = MemoryHostStore()
        let model = Self.model(store: store, factory: ChannelFactory(host))
        Self.atDetails(model)

        await model.testConnection()

        #expect(model.phase == .needsUpdate(try #require(HerdrVersion("0.9.0"))))
        #expect(model.canSave)
        // 標題、內文、按鈕三處一致:已連上、herdr 要更新、可以先加入。
        let text = try #require(HerdrTooOldText(phase: model.phase, canSave: model.canSave))
        #expect(text.title == "Connected")
        #expect(text.message == "herdr on that host is too old. You can add the host now and update herdr there later.")
        let saved = try #require(model.save())
        #expect(store.hosts.map(\.id) == [saved.id])
    }

    @Test("第一頁先問電腦的作業系統;選了之後問連線方式")
    func startsWithSystem() {
        let model = Self.model()
        #expect(model.step == .system)
        #expect(!model.canGoBack)
        model.choose(.macOS)
        #expect(model.step == .kind)
    }

    @Test("連線方式頁的建議:Mac 是 HTTPS;Linux 與 Windows 是 SSH")
    func recommendedKindDependsOnSystem() {
        let expected: [(HostOperatingSystem, AddHostGuideModel.Kind)] = [(.macOS, .https), (.linux, .ssh), (.windows, .ssh)]
        for (system, kind) in expected {
            let model = Self.model()
            model.choose(system)
            #expect(model.recommendedKind == kind)
        }
    }

    @Test("Windows 選 SSH 後只有 SSH;Mac 與 Linux 選 HTTPS 後直接裝主機服務")
    func kindLeadsToNextStep() {
        let ssh = Self.model()
        ssh.choose(.windows)
        ssh.choose(.ssh)
        #expect(ssh.step == .sshMethod)
        let https = Self.model()
        https.choose(.macOS)
        https.choose(.https)
        #expect(https.step == .install)
    }

    @Test("第一層選項是 HTTPS、SSH、中繼;沒有中繼設定時不列中繼,建議的排前面")
    func firstLevelKinds() {
        let mac = Self.model()
        mac.choose(.macOS)
        #expect(mac.availableKinds == [.https, .ssh])
        let linux = Self.model()
        linux.choose(.linux)
        #expect(linux.availableKinds == [.ssh, .https])
        linux.attachRelaySetup(AddHostGuideRelayTests.setup())
        #expect(linux.availableKinds == [.ssh, .https, .relay])
        mac.attachRelaySetup(AddHostGuideRelayTests.setup())
        #expect(mac.availableKinds == [.https, .ssh, .relay])
    }

    @Test("選中繼:不多疊引導步驟(走現有中繼設定流程),選過的是中繼")
    func choosingRelayLeavesStepAlone() {
        let model = Self.model()
        model.attachRelaySetup(AddHostGuideRelayTests.setup())
        model.choose(.macOS)
        model.choose(.relay)
        #expect(model.step == .kind)
        #expect(model.kind == .relay)
    }

    @Test("Mac 與 Linux 可選 Tailscale SSH 或原生 SSH;Windows 只有 OpenSSH")
    func sshMethodsDependOnSystem() {
        for system in [HostOperatingSystem.macOS, .linux] {
            let model = Self.model()
            model.choose(system)
            model.choose(.ssh)
            #expect(model.step == .sshMethod)
            #expect(model.availableSSHMethods == [.tailscale, .native])
        }
        let windows = Self.model()
        windows.choose(.windows)
        windows.choose(.ssh)
        #expect(windows.availableSSHMethods == [.native])
    }

    @Test("Mac 選 SSH 時 Tailscale SSH 標為進階(要開源 tailscaled);Linux 仍是建議;原生 SSH 不標示")
    func tailscaleSSHBadgeDependsOnSystem() {
        let mac = Self.model()
        mac.choose(.macOS)
        mac.choose(.ssh)
        #expect(mac.badge(for: .tailscale) == .advanced)
        #expect(mac.badge(for: .native) == nil)

        let linux = Self.model()
        linux.choose(.linux)
        linux.choose(.ssh)
        #expect(linux.badge(for: .tailscale) == .recommended)
        #expect(linux.badge(for: .native) == nil)

        let windows = Self.model()
        windows.choose(.windows)
        windows.choose(.ssh)
        #expect(windows.availableSSHMethods == [.native])
        #expect(windows.badge(for: .native) == nil)
    }

    @Test("Tailscale SSH:開啟 SSH 的步驟帶可拷貝的 `sudo tailscale set --ssh`")
    func tailscaleEnableSteps() {
        let model = Self.model()
        Self.atEnable(model)
        #expect(model.step == .enable)
        let commands = model.enableInstructions.compactMap(\.command)
        #expect(commands.contains("sudo tailscale set --ssh"))
    }

    @Test("按「我已經開好了」進到填主機;Port 預設 22,不填主機與帳號就不能往下")
    func detailsRequireHostAndUsername() {
        let model = Self.model()
        Self.atEnable(model)
        model.advance()
        #expect(model.step == .details)
        #expect(model.port == "22")
        #expect(!model.canAdvance)
        model.address = "studio-mac"
        #expect(!model.canAdvance)
        model.username = "ray"
        #expect(model.canAdvance)
        model.port = "70000"
        #expect(!model.canAdvance, "Port 超出範圍")
    }

    @Test("每個欄位附怎麼查的指令:帳號 macOS／Linux 是 whoami、Windows 是 $env:USERNAME;Tailscale 的主機用 tailscale ip -4")
    func fieldHelpCommands() {
        let mac = Self.model()
        Self.atEnable(mac)
        #expect(mac.help(for: .username)?.command == "whoami")
        #expect(mac.help(for: .address)?.command == "tailscale ip -4")

        let linux = Self.model()
        Self.atEnable(linux, system: .linux)
        #expect(linux.help(for: .username)?.command == "whoami")

        let windows = Self.model()
        windows.choose(.windows)
        windows.choose(.ssh)
        windows.choose(.native)
        #expect(windows.help(for: .username)?.command == "$env:USERNAME")
    }

    @Test("可以返回上一步，答案還在;第一頁不能返回")
    func backKeepsAnswers() {
        let model = Self.model()
        Self.atEnable(model)
        model.advance()
        model.address = "studio-mac"
        model.back()
        #expect(model.step == .enable)
        model.back()
        #expect(model.step == .sshMethod)
        #expect(model.sshMethod == .tailscale)
        model.back()
        #expect(model.step == .kind)
        model.back()
        #expect(model.step == .system)
        model.back()
        #expect(model.step == .system)
        #expect(model.address == "studio-mac")
    }

    @Test("走完 Tailscale SSH:測試連線(第一次連線自動記住 key,不問信任)、通過後儲存成 Tailscale SSH 主機")
    func tailscalePathSavesHost() async throws {
        let store = MemoryHostStore()
        let healthy = await HostEditorModelTests.healthyHost()
        let factory = ChannelFactory(await HostEditorModelTests.unverifiedHost(), healthy)
        let model = Self.model(store: store, factory: factory)
        Self.atDetails(model)

        await model.testConnection()
        #expect(model.step == .test)
        guard case .tested = model.phase else { Issue.record("應該通過測試:\(model.phase)"); return }
        #expect(store.hosts.isEmpty, "測試通過還沒儲存")

        let saved = try #require(model.save())
        #expect(model.step == .finished)
        #expect(store.hosts == [saved])
        #expect(saved.connectionMethod == .tailscaleSSH)
        #expect(saved.ssh?.endpoint == SSHEndpoint(host: "studio-mac", port: 22, username: "ray"))
        #expect(saved.ssh?.hostKeyPin == Self.fingerprint)
        #expect(saved.operatingSystem == .macOS)
        #expect(saved.name == "studio-mac", "名稱預設取主機名稱第一段")
        #expect(model.savedHost == saved)
    }

    @Test("主機名稱帶網域時，名稱取第一段")
    func defaultName() async throws {
        let store = MemoryHostStore()
        let model = Self.model(store: store, factory: ChannelFactory(await HostEditorModelTests.healthyHost()))
        Self.atDetails(model, address: "studio.tail1234.ts.net")
        await model.testConnection()
        #expect(try #require(model.save()).name == "studio")
    }

    @Test("沒通過測試不能儲存;返回回到填主機，不留下主機")
    func notTestedLeavesNothing() async {
        let store = MemoryHostStore()
        let broken = FakeHost()
        await broken.failConnection(with: SSHConnectionError.hostKeyChanged(presented: Self.fingerprint, pinned: HostEditorModelTests.otherFingerprint))
        let model = Self.model(store: store, factory: ChannelFactory(broken))
        Self.atDetails(model)
        await model.testConnection()
        #expect(model.save() == nil)
        model.back()
        #expect(model.step == .details)
        #expect(model.phase == .editing)
        #expect(store.hosts.isEmpty)
    }

    @Test("測試之後改了主機就要重測才能儲存")
    func editingAfterTestBlocksSave() async {
        let factory = ChannelFactory(await HostEditorModelTests.healthyHost())
        let model = Self.model(factory: factory)
        Self.atDetails(model)
        await model.testConnection()
        model.address = "other-mac"
        #expect(model.save() == nil)
    }
}

/// 底部面板在鍵盤升起時的顯示規則(#812)。
@Suite("新增主機引導的底部面板與鍵盤")
struct AddHostGuideBottomPanelTests {
    @Test("沒有欄位聚焦時顯示面板")
    func shownWhenNotEditing() {
        #expect(AddHostGuideModel.showsBottomPanel(editing: nil))
    }

    @Test("任一欄位聚焦(鍵盤升起)時收起面板", arguments: [
        AddHostGuideModel.Field.address, .port, .username, .pairAddress, .pairPort, .pairingCode, .password, .privateKey,
    ])
    func hiddenWhenEditing(field: AddHostGuideModel.Field) {
        #expect(!AddHostGuideModel.showsBottomPanel(editing: field))
    }

    @Test("欄位聚焦時捲到那個欄位,不被鍵盤上方的「完成／下一步」列蓋住(#832)", arguments: [
        AddHostGuideModel.Field.address, .port, .username, .pairAddress, .pairPort, .pairingCode, .password, .privateKey,
    ])
    func focusingScrollsToField(field: AddHostGuideModel.Field) {
        #expect(AddHostGuideModel.scrollTarget(after: nil, focus: field, step: .pair, manualPairingExpanded: true) == .field(field))
        #expect(AddHostGuideModel.scrollTarget(after: .pairAddress, focus: field, step: .pair, manualPairingExpanded: true) == .field(field))
    }

    @Test("配對頁收起鍵盤:底部面板回來,捲到手動輸入的底部,配對碼欄不在面板底下(#832)")
    func dismissingOnPairShowsAllPairFields() {
        #expect(AddHostGuideModel.scrollTarget(after: .pairPort, focus: nil, step: .pair, manualPairingExpanded: true) == .pairBottom)
    }

    @Test("其他頁收起鍵盤:捲回剛才的欄位;本來就沒有焦點不捲")
    func dismissingElsewhereKeepsFieldVisible() {
        #expect(AddHostGuideModel.scrollTarget(after: .port, focus: nil, step: .details, manualPairingExpanded: false) == .field(.port))
        #expect(AddHostGuideModel.scrollTarget(after: nil, focus: nil, step: .details, manualPairingExpanded: false) == nil)
    }
}
