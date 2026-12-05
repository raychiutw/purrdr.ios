#if os(macOS)
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Synchronization
import Testing

/// 設定頁的「Codex 啟動器」(行為規格 §4.2、ADR-0002、#796):狀態以主機服務回報為準,
/// 打開要使用者確認,已安裝的(含先前 app 用 SSH 裝的)可以還原,Windows 說明做不到。
@MainActor
@Suite("Codex 啟動器", .timeLimit(.minutes(1)))
struct CodexLauncherModelTests {
    func model(_ launcher: FakeCodexLauncher) -> CodexLauncherModel {
        CodexLauncherModel(host: launcher)
    }

    @Test("讀到的狀態:沒裝是關閉、已安裝是開啟(可還原)、平台不支援是不支援")
    func loadReflectsHostStatus() async {
        let notInstalled = model(FakeCodexLauncher(isInstalled: false, isSupported: true))
        await notInstalled.load()
        #expect(notInstalled.state == .off)

        let installed = model(FakeCodexLauncher(isInstalled: true, isSupported: true))
        await installed.load()
        #expect(installed.state == .on)
        #expect(installed.isOn)

        let windows = model(FakeCodexLauncher(isInstalled: false, isSupported: false))
        await windows.load()
        #expect(windows.state == .unsupported)
        #expect(!windows.isOn)
    }

    @Test("已安裝就算平台標示不支援,也能還原")
    func installedStaysRemovable() async {
        let launcher = FakeCodexLauncher(isInstalled: true, isSupported: false)
        let model = model(launcher)

        await model.load()
        await model.turnOff()

        #expect(model.state == .off)
        #expect(launcher.restoreCount == 1)
    }

    @Test("讀不到狀態(主機服務太舊或連不上):不能操作,說明原因,不退回 SSH")
    func loadFailureIsReported() async {
        let launcher = FakeCodexLauncher(failure: HostServiceError.hostServiceUpdateRequired(.codexLauncher, installedVersion: "0.19.0"))
        let model = model(launcher)

        await model.load()

        #expect(model.state == .unavailable)
        #expect(model.message != nil)
    }

    @Test("打開:先請使用者確認,確認前主機不變,取消就回到關閉")
    func asksForConsent() async {
        let launcher = FakeCodexLauncher(isInstalled: false, isSupported: true)
        let model = model(launcher)
        await model.load()

        await model.request()
        #expect(model.state == .confirming)
        #expect(launcher.installCount == 0)

        model.cancelConsent()
        #expect(model.state == .off)
        #expect(launcher.installCount == 0)
    }

    @Test("確認後安裝;關閉後移除")
    func installAndRemove() async {
        let launcher = FakeCodexLauncher(isInstalled: false, isSupported: true)
        let model = model(launcher)
        await model.load()

        await model.request()
        await model.confirm()
        #expect(model.state == .on)
        #expect(launcher.installCount == 1)

        await model.turnOff()
        #expect(model.state == .off)
        #expect(launcher.restoreCount == 1)
    }

    @Test("主機回 unsupported 時的說明不寫死 Windows")
    func unsupportedMessageDoesNotMentionPlatform() {
        let text = CodexLauncherModel.describe(CodexLauncherError.unsupported).text
        #expect(text == "This host can’t use the Codex launcher.")
        #expect(!text.contains("Windows"))
    }

    @Test("~/.local/bin/codex 是使用者自己的:安裝被拒絕,維持關閉並說明")
    func refusesExistingCodex() async {
        let launcher = FakeCodexLauncher(isInstalled: false, isSupported: true, installFailure: CodexLauncherError.codexAlreadyThere)
        let model = model(launcher)
        await model.load()

        await model.request()
        await model.confirm()

        #expect(model.state == .off)
        #expect(model.message != nil)
    }

    @Test("移除失敗:維持開啟並說明")
    func removeFailureKeepsOn() async {
        let launcher = FakeCodexLauncher(isInstalled: true, isSupported: true, restoreFailure: HostServiceError.connectionLost)
        let model = model(launcher)
        await model.load()

        await model.turnOff()

        #expect(model.state == .on)
        #expect(model.message != nil)
    }

    @Test("不支援的主機不能打開")
    func unsupportedCannotRequest() async {
        let launcher = FakeCodexLauncher(isInstalled: false, isSupported: false)
        let model = model(launcher)
        await model.load()

        await model.request()

        #expect(model.state == .unsupported)
    }
}

/// 依指定狀態回應的 Codex 啟動器,並記錄安裝與還原次數。
final class FakeCodexLauncher: CodexLauncherProviding, @unchecked Sendable {
    private let counts = Mutex<(install: Int, restore: Int)>((0, 0))
    private let isInstalled: Bool
    private let isSupported: Bool
    private let failure: (any Error)?
    private let installFailure: (any Error)?
    private let restoreFailure: (any Error)?

    init(
        isInstalled: Bool = false, isSupported: Bool = true, failure: (any Error)? = nil,
        installFailure: (any Error)? = nil, restoreFailure: (any Error)? = nil
    ) {
        self.isInstalled = isInstalled
        self.isSupported = isSupported
        self.failure = failure
        self.installFailure = installFailure
        self.restoreFailure = restoreFailure
    }

    var installCount: Int { counts.withLock { $0.install } }
    var restoreCount: Int { counts.withLock { $0.restore } }

    func inspect() async throws -> CodexLauncherInspection {
        if let failure { throw failure }
        return CodexLauncherInspection(isInstalled: isInstalled, isSupported: isSupported)
    }

    func install() async throws {
        if let installFailure { throw installFailure }
        counts.withLock { $0.install += 1 }
    }

    func restore() async throws {
        if let restoreFailure { throw restoreFailure }
        counts.withLock { $0.restore += 1 }
    }
}
#endif
