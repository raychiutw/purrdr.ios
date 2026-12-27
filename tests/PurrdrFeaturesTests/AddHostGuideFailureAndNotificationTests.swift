import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導的連線失敗提醒與最後一頁(#345):提醒依前面的選擇;最後一頁有 Plus 開通知、沒有就一行提示,SSH 主機另提主機服務。
@MainActor
@Suite("新增主機引導:失敗提醒與最後一頁")
struct AddHostGuideFailureAndNotificationTests {
    static func failingModel(
        system: HostOperatingSystem = .macOS, method: AddHostGuideModel.SSHMethod, location: AddHostGuideModel.Location? = nil
    ) async -> AddHostGuideModel {
        let broken = FakeHost()
        await broken.failConnection(with: SSHConnectionError.connectionLost)
        let model = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory(broken).make)
        model.choose(system)
        model.choose(.ssh)
        model.choose(method)
        model.advance()
        if method == .native, let location {
            model.choose(location)
            model.address = "192.168.1.20"
        } else {
            model.address = "studio-mac"
        }
        model.username = "ray"
        if method == .native {
            model.advance()
            model.choose(authentication: .password)
            model.password = "secret"
        }
        model.advance()
        await model.testConnection()
        return model
    }

    @Test("連線失敗時帶出分段診斷(#898):斷線算網路那段,原始原因在進階資訊")
    func failureCarriesDiagnosis() async throws {
        let model = await Self.failingModel(method: .tailscale)
        let diagnosis = try #require(model.failureDiagnosis)
        #expect(diagnosis.failedSegment?.kind == .network)
        #expect(model.failureDetails == diagnosis.rawReason)
        #expect(diagnosis.rawReason?.isEmpty == false)
    }

    @Test("主機身分變了不是連線問題:不帶診斷")
    func hostKeyChangedHasNoDiagnosis() async {
        let changed = FakeHost()
        await changed.failConnection(
            with: SSHConnectionError.hostKeyChanged(presented: AddHostGuideModelTests.fingerprint, pinned: HostEditorModelTests.otherFingerprint))
        let model = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory(changed).make)
        model.choose(.macOS)
        model.choose(.ssh)
        model.choose(.tailscale)
        model.advance()
        model.address = "studio-mac"
        model.username = "ray"
        model.advance()
        await model.testConnection()
        #expect(model.failureDiagnosis == nil)
    }

    @Test("HTTPS 失敗也帶診斷,段落是 HTTPS 的(沒有登入、有 Purrdr 的連結)")
    func httpsFailureCarriesDiagnosis() async throws {
        let rig = try await AddHostGuideHTTPSTests.rig()
        AddHostGuideHTTPSTests.atInstall(rig.model)
        rig.model.advance()
        rig.model.pairAddress = "studio.tail1234.ts.net"
        rig.model.pairingCode = "ZZZZ-ZZZZ"
        rig.model.advance()
        await rig.model.testConnection()
        guard case .failed = rig.model.phase else { Issue.record("應該失敗:\(rig.model.phase)"); return }
        let diagnosis = try #require(rig.model.failureDiagnosis)
        #expect(diagnosis.segments.map(\.kind).contains(.link))
        #expect(!diagnosis.segments.map(\.kind).contains(.signIn))
    }

    // MARK: - 最後一頁

    static func saved(signedIn: Bool) async throws -> AddHostGuideModel {
        let model = AddHostGuideModel(
            store: MemoryHostStore(), isSignedIn: { signedIn }, makeChannel: ChannelFactory(await HostEditorModelTests.healthyHost()).make)
        model.choose(.macOS)
        model.choose(.ssh)
        model.choose(.tailscale)
        model.advance()
        model.address = "studio-mac"
        model.username = "ray"
        model.advance()
        await model.testConnection()
        _ = try #require(model.save())
        await model.loadNotificationOffer()
        return model
    }

    @Test("登入了(不需要 Plus):最後一頁給這台主機的開啟通知開關")
    func plusOffersToggle() async throws {
        let model = try await Self.saved(signedIn: true)
        #expect(model.step == .finished)
        #expect(model.notificationOffer == .toggle)
    }

    @Test("沒登入:一行登入提示,不擋完成")
    func signedOutOffersSignIn() async throws {
        let model = try await Self.saved(signedIn: false)
        #expect(model.notificationOffer == .signIn)
        #expect(model.step == .finished)
        #expect(model.savedHost != nil)
    }

    @Test("SSH 主機提示可再裝主機服務;HTTPS 主機不提")
    func hostServiceHintOnlyForSSH() async throws {
        let ssh = try await Self.saved(signedIn: true)
        #expect(ssh.suggestsHostService)
        let rig = try await AddHostGuideHTTPSTests.rig(shortcut: .importLink(AddHostGuideHTTPSTests.pairingURL))
        await rig.model.testConnection()
        _ = try #require(rig.model.save())
        #expect(!rig.model.suggestsHostService)
    }

    @Test("最後一頁的通知說明依狀態:可開、需要登入、唯讀、還沒配對")
    func notificationNotePerState() async throws {
        let signedIn = try await Self.saved(signedIn: true)
        #expect(signedIn.notificationNote(support: .supported, isReadOnly: false, isOn: false) == .turnOn)
        #expect(signedIn.notificationNote(support: .supported, isReadOnly: true, isOn: false) == .readOnly)
        #expect(signedIn.notificationNote(support: .needsPairing, isReadOnly: false, isOn: false) == .needsPairing)
        #expect(signedIn.notificationNote(support: .demoHost, isReadOnly: false, isOn: false) == nil)
        let signedOut = try await Self.saved(signedIn: false)
        #expect(signedOut.notificationNote(support: .supported, isReadOnly: false, isOn: false) == .signInRequired)
    }

    @Test("開關已開啟:不再顯示「打開後」的說明")
    func noTurnOnNoteOnceOn() async throws {
        let signedIn = try await Self.saved(signedIn: true)
        #expect(signedIn.notificationNote(support: .supported, isReadOnly: false, isOn: true) == nil)
    }

    @Test("通知說明文字:只有可開的提到傳送測試通知,唯讀與未登入各說原因")
    func notificationNoteTexts() {
        typealias Note = AddHostGuideModel.NotificationNote
        #expect(Note.turnOn.text.contains("Send Test Notification"))
        #expect(!Note.readOnly.text.contains("Send Test Notification"))
        #expect(!Note.signInRequired.text.contains("Send Test Notification"))
        #expect(!Note.needsPairing.text.contains("Send Test Notification"))
        #expect(Set([Note.turnOn, .signInRequired, .readOnly, .needsPairing].map(\.text)).count == 4)
    }

    @Test("最後一頁以前沒有通知說明")
    func noNoteBeforeFinish() async {
        let model = AddHostGuideModel(store: MemoryHostStore(), isSignedIn: { true }, makeChannel: ChannelFactory().make)
        await model.loadNotificationOffer()
        #expect(model.notificationNote(support: .supported, isReadOnly: false, isOn: false) == nil)
    }

    @Test("最後一頁以前不提供通知選項")
    func noOfferBeforeFinish() async {
        let model = AddHostGuideModel(store: MemoryHostStore(), isSignedIn: { true }, makeChannel: ChannelFactory().make)
        await model.loadNotificationOffer()
        #expect(model.notificationOffer == nil)
        #expect(!model.suggestsHostService)
    }

    @Test("HostsModel 建的引導接上推播服務的 Plus 判斷:有 Plus 的會員在最後一頁看得到開關")
    func hostsModelGuideKnowsPlus() async throws {
        let hosts = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), push: HostServiceUpdateTests.pushService(),
            makeChannel: ChannelFactory(await HostEditorModelTests.healthyHost()).make)
        let model = hosts.screens.makeAddHostGuide()
        model.attachHostServiceInstaller { _ in nil }  // 這題只看最後一頁的通知判斷,略過主機服務那一頁(#778)
        model.attachHerdrSetup { _ in nil }  // 同上,略過「還差一步」(#1580)
        model.choose(.macOS)
        model.choose(.ssh)
        model.choose(.tailscale)
        model.advance()
        model.address = "studio-mac"
        model.username = "ray"
        model.advance()
        await model.testConnection()
        _ = try #require(model.save())
        await model.runHerdrSetup()
        await model.loadNotificationOffer()
        #expect(model.notificationOffer == .toggle)
    }
}
