import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 主機首頁「安裝或更新主機服務」入口(#778):SSH 主機在需要更新或讀取失敗時才有,其他情況沒有。
@Suite("主機首頁：安裝或更新主機服務入口")
struct HostServiceInstallEntryTests {
    static let loaded = HostServiceStatusModel.Content.loaded(
        HostServiceUpdateStatus(installedVersion: "0.19.0", updateAvailable: false, autoUpdate: true))

    @Test("SSH 主機(有安裝器)主機服務太舊或讀取失敗:有入口")
    func offeredWhenOutdatedOrFailed() {
        let tooOld = HostServiceStatusModel.Content.needsNewerHostService(installedVersion: "0.10.0")
        let failed = HostServiceStatusModel.Content.failed(DisplayedError(error: HostServiceError.connectionLost))
        #expect(HostHomeLayout.offersHostServiceInstall(content: tooOld, hasInstaller: true))
        #expect(HostHomeLayout.offersHostServiceInstall(content: failed, hasInstaller: true))
    }

    @Test("SSH 主機低於最低版本但可從 app 更新:照舊有安裝入口,也照舊自動詢問;HTTPS 主機沒有安裝入口")
    func offeredWhenOutdatedButUpdatable() {
        let outdated = HostServiceStatusModel.Content.outdated(
            HostServiceUpdateStatus(installedVersion: "0.29.1", latestVersion: "0.30.0", updateAvailable: true, autoUpdate: true))
        #expect(HostHomeLayout.offersHostServiceInstall(content: outdated, hasInstaller: true))
        #expect(!HostHomeLayout.offersHostServiceInstall(content: outdated, hasInstaller: false))
        #expect(HostHomeLayout.needsHostServiceUpgrade(content: outdated))
    }

    @Test("主機服務正常、讀取中或不是安裝版:沒有入口")
    func hiddenWhenHealthy() {
        for content in [Self.loaded, .loading, .notInstalledCopy] {
            #expect(!HostHomeLayout.offersHostServiceInstall(content: content, hasInstaller: true))
        }
    }

    @Test("HTTPS 或 Demo 主機(沒有安裝器):即使需要更新或失敗也沒有入口")
    func hiddenWithoutInstaller() {
        let tooOld = HostServiceStatusModel.Content.needsNewerHostService(installedVersion: nil)
        let failed = HostServiceStatusModel.Content.failed(DisplayedError(error: HostServiceError.connectionLost))
        #expect(!HostHomeLayout.offersHostServiceInstall(content: tooOld, hasInstaller: false))
        #expect(!HostHomeLayout.offersHostServiceInstall(content: failed, hasInstaller: false))
    }
}
