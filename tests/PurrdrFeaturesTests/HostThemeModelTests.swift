#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 主機主題(#23):每台主機個別同意後寫主題參考檔、讀主機 herdr 的配色;關閉時還原。
/// 主機上的讀取與參考檔都經主機服務(#757、#783);這裡以 `FakeThemeHost` 扮演主機服務的 `herdr_theme`／`theme_reference.*`。
@MainActor
@Suite("主機主題")
struct HostThemeModelTests {
    let host = FakeThemeHost(toml: "[theme]\nname = \"dracula\"\n")
    let consent = InMemoryHostWriteConsentStore()

    func model(hostID: String = "mac") -> HostThemeModel {
        HostThemeModel(host: host, hostID: hostID, consent: consent, sleep: { _ in })
    }

    @Test("還沒同意：用 App 自己的配色，不碰主機")
    func offUntilConsent() async {
        let model = model()
        await model.refresh()
        #expect(model.state == .off)
        #expect(model.theme == nil)
        #expect(await host.calls == 0)
    }

    @Test("同意流程：先說明以哪個使用者寫入，確認後寫參考檔、記住同意、套用主機配色")
    func consentThenApply() async throws {
        let model = model()
        await model.requestTheme()
        #expect(model.state == .confirming(user: FakeThemeHost.user))
        #expect(await host.installed == false)

        await model.confirm()
        #expect(model.state == .on)
        #expect(consent.isGranted(HostWriteFeatureID.theme, host: "mac"))
        #expect(model.theme?.name == "dracula")
        #expect(await host.installed)
    }

    @Test("取消：主機不變、不套用")
    func cancel() async throws {
        let model = model()
        await model.requestTheme()
        model.cancelConsent()
        #expect(model.state == .off)
        #expect(model.theme == nil)
        #expect(!consent.isGranted(HostWriteFeatureID.theme, host: "mac"))
        #expect(await host.installed == false)
    }

    @Test("關閉：移除參考檔、撤銷同意、回到 App 配色")
    func turnOffRestores() async throws {
        let model = model()
        await model.requestTheme()
        await model.confirm()
        await model.turnOff()
        #expect(model.state == .off)
        #expect(model.theme == nil)
        #expect(!consent.isGranted(HostWriteFeatureID.theme, host: "mac"))
        #expect(await host.installed == false)
        #expect(await host.restores == 1)
    }

    @Test("已同意的主機：啟動就讀主題;讀取失敗保留目前的主題")
    func keepsThemeWhenReadFails() async throws {
        consent.grant(HostWriteFeatureID.theme, host: "mac")
        let model = model()
        #expect(model.state == .on)
        await model.refresh()
        #expect(model.theme?.name == "dracula")

        await host.failReads()
        await model.refresh()
        #expect(model.theme?.name == "dracula")
    }

    @Test("主機 config 改了：下次讀取就換配色")
    func picksUpChanges() async throws {
        consent.grant(HostWriteFeatureID.theme, host: "mac")
        let model = model()
        await model.refresh()
        await host.setTOML("[theme]\nname = \"nord\"\n")
        await model.refresh()
        #expect(model.theme?.name == "nord")
    }

    @Test("config 沒變：之後的讀取帶已知版本(主機只回 unchanged),主題照舊")
    func laterReadsCarryKnownVersion() async throws {
        consent.grant(HostWriteFeatureID.theme, host: "mac")
        let model = model()
        await model.refresh()
        await model.refresh()

        let known = await host.knownVersions
        #expect(known.count == 2)
        #expect(known.last ?? nil != nil, "第二次讀沒帶已知版本")
        #expect(model.theme?.name == "dracula")
    }

    @Test("多個視窗同時套用同一台主機的主題：只有一個讀取迴圈")
    func windowsShareOneReader() async throws {
        consent.grant(HostWriteFeatureID.theme, host: "mac")
        let sleeper = RecordingSleeper()
        let model = HostThemeModel(host: host, hostID: "mac", consent: consent, sleep: sleeper.sleep)

        let first = Task { await model.liveUpdates.attach() }
        let second = Task { await model.liveUpdates.attach() }
        for _ in 0..<2000 where await sleeper.requested.isEmpty || model.liveUpdates.viewers < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(50))

        #expect(await sleeper.requested == [.seconds(10)])
        #expect(await host.calls == 1)
        first.cancel()
        second.cancel()
    }

    @Test("主機服務提供主題(不回報使用者):確認時沒有使用者名稱;讀到 unchanged 沿用主題;讀取失敗保留目前主題")
    func hostServiceProvider() async {
        let provider = ScriptedThemeProvider()
        let model = HostThemeModel(host: provider, hostID: "svc", consent: consent, sleep: { _ in })

        await model.requestTheme()
        #expect(model.state == .confirming(user: nil))
        await model.confirm()
        #expect(model.state == .on)
        #expect(model.theme?.name == "dracula")

        await model.refresh()
        #expect(await provider.knownVersions == [nil, HostFileVersion(checksum: "v1")])
        #expect(model.theme?.name == "dracula")

        await provider.failReads()
        await model.refresh()
        #expect(model.theme?.name == "dracula")
    }
}

/// 第一次讀回 dracula(版本 v1),之後版本沒變回 unchanged;`failReads()` 後讀取丟錯。
private actor ScriptedThemeProvider: HostThemeProviding {
    private(set) var knownVersions: [HostFileVersion?] = []
    private var failing = false

    func failReads() { failing = true }

    func inspect() async throws -> HostThemeInspection { HostThemeInspection(user: nil, isInstalled: false) }
    func install() async throws {}
    func restore() async throws {}

    func readTheme(ifChangedFrom known: HostFileVersion?) async throws -> HostFileUpdate<HostTheme> {
        knownVersions.append(known)
        if failing { throw HostServiceError.herdrUnavailable }
        guard known == nil else { return .unchanged }
        return .changed(HostTheme(config: HerdrThemeConfig(toml: "[theme]\nname = \"dracula\"\n")), version: HostFileVersion(checksum: "v1"))
    }
}
/// 扮演主機服務的主題:回 herdr 的設定(版本是內容)、參考檔的安裝與還原。
actor FakeThemeHost: HostThemeProviding {
    static let user = "demo"
    private var toml: String
    private var failing = false
    private(set) var installed = false
    private(set) var restores = 0
    private(set) var knownVersions: [HostFileVersion?] = []
    /// 讀主題的次數。
    var calls: Int { knownVersions.count }

    init(toml: String) { self.toml = toml }

    func setTOML(_ text: String) { toml = text }
    func failReads() { failing = true }

    func inspect() async throws -> HostThemeInspection { HostThemeInspection(user: Self.user, isInstalled: installed) }
    func install() async throws { installed = true }
    func restore() async throws {
        installed = false
        restores += 1
    }

    func readTheme(ifChangedFrom known: HostFileVersion?) async throws -> HostFileUpdate<HostTheme> {
        knownVersions.append(known)
        if failing { throw HostServiceError.herdrUnavailable }
        let version = HostFileVersion(checksum: String(toml.hashValue))
        guard known != version else { return .unchanged }
        return .changed(HostTheme(config: HerdrThemeConfig(toml: toml)), version: version)
    }
}
#endif
