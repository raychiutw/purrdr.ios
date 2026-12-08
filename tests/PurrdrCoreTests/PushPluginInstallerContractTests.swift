import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 推播外掛安裝的共同行為(spec #261):每個實作都要一樣，畫面 model 換實作不必改。
@Suite("推播外掛安裝：各實作的共同行為")
struct PushPluginInstallerContractTests {
    static let endpoint = URL(string: "https://backend.test/v1/push")!

    /// SSH 主機也經主機服務(#783),所以只有替身與主機服務兩個實作。
    static let kinds: [InstallerKind] = [.fake, .hostService]

    func pairing(muted: Set<String> = []) -> PushPairingFile {
        PushPairingFile(endpoint: Self.endpoint, key: .generate(), muted: muted)
    }

    @Test("乾淨的主機：沒有外掛、沒有配對", arguments: kinds)
    func cleanHost(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }

        let status = try await host.installer("aaaaaaaaaaaaaaaa").status()

        #expect(!status.isPaired)
        #expect(!status.pluginInstalled)
        #expect(status.otherPairedDevices == 0)
    }

    @Test("安裝：這支裝置已配對、外掛已安裝", arguments: kinds)
    func installPairsAndInstallsPlugin(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let installer = host.installer("aaaaaaaaaaaaaaaa")

        try await installer.install(pairing())

        let status = try await installer.status()
        #expect(status.isPaired)
        #expect(status.pluginInstalled)
    }

    @Test("兩支裝置：各自看到另一支，移除一支外掛還在，最後一支移除外掛才移除", arguments: kinds)
    func multipleDevicesShareThePlugin(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let phone = host.installer("aaaaaaaaaaaaaaaa")
        let pad = host.installer("bbbbbbbbbbbbbbbb")
        try await phone.install(pairing())
        try await pad.install(pairing())

        #expect(try await phone.status().otherPairedDevices == 1)

        try await phone.remove()
        let padStatus = try await pad.status()
        #expect(padStatus.isPaired)
        #expect(padStatus.pluginInstalled)
        #expect(padStatus.otherPairedDevices == 0)
        #expect(try await phone.status().isPaired == false)

        try await pad.remove()
        #expect(try await pad.status().pluginInstalled == false)
    }

    @Test("使用者自己裝的外掛：移除配對時不移除外掛", arguments: kinds)
    func pluginInstalledOutsidePurrdrStays(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        try host.installPluginOutsidePurrdr()
        let installer = host.installer("aaaaaaaaaaaaaaaa")

        try await installer.install(pairing())
        try await installer.remove()

        let status = try await installer.status()
        #expect(status.pluginInstalled)
        #expect(!status.isPaired)
    }

    @Test("安裝外掛失敗：丟出 herdr 的訊息，主機回到安裝前", arguments: kinds)
    func failedInstallRollsBack(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        try host.failPluginInstall("git clone failed")
        let installer = host.installer("aaaaaaaaaaaaaaaa")

        await #expect(throws: PushPluginError.pluginInstallFailed("git clone failed")) {
            try await installer.install(pairing())
        }

        let status = try await installer.status()
        #expect(!status.isPaired)
        #expect(!status.pluginInstalled)
    }

    @Test("沒有配對時改靜音清單：notPaired", arguments: kinds)
    func updatingMutedWithoutPairingFails(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }

        await #expect(throws: PushPluginError.notPaired) {
            try await host.installer("aaaaaaaaaaaaaaaa").updateMuted(["session-1"])
        }
    }

    @Test("改靜音清單後仍是已配對", arguments: kinds)
    func updatingMutedKeepsPairing(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let installer = host.installer("aaaaaaaaaaaaaaaa")
        try await installer.install(pairing(muted: ["old"]))

        try await installer.updateMuted(["session-1"])

        #expect(try await installer.status().isPaired)
    }

    @Test("另一個實例(app 重開後)也能改靜音清單，配對密鑰不變", arguments: kinds)
    func updatingMutedFromAFreshInstaller(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        try await host.installer("aaaaaaaaaaaaaaaa").install(pairing(muted: ["old"]))

        try await host.installer("aaaaaaaaaaaaaaaa").updateMuted(["session-1"])

        #expect(try await host.installer("aaaaaaaaaaaaaaaa").status().isPaired)
    }

    @Test("查狀態回報這支裝置配對密鑰的雜湊(#955);沒有配對時沒有", arguments: kinds)
    func statusReportsKeyHash(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let installer = host.installer("aaaaaaaaaaaaaaaa")
        #expect(try await installer.status().keyHash == nil)

        let file = pairing()
        try await installer.install(file)
        #expect(try await installer.status().keyHash == file.key.hash)

        try await installer.remove()
        #expect(try await installer.status().keyHash == nil)
    }

    @Test("雜湊算法對齊 purrdr.server 的 pairingKeyHash(#955)")
    func keyHashIsSHA256OfDecodedKey() throws {
        // 密鑰 hex 解碼成 32 bytes 後取 SHA-256(32 個 0 bytes 的已知向量)。
        let key = try #require(PushPairingKey(hex: String(repeating: "00", count: 32)))
        #expect(key.hash == "66687aadf862bd776c8fc18b8e9f8e20089714856ee233b3902a591d0d5f2925")
    }

    @Test("通知帶內容:預設關;改設定後主機回報開;只改靜音不動它;可再關", arguments: kinds)
    func previewFlagRoundTrips(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let installer = host.installer("aaaaaaaaaaaaaaaa")
        try await installer.install(pairing())

        var status = try await installer.status()
        #expect(status.supportsPreview)
        #expect(status.includePreview == false)

        try await installer.updateMuted(["s1"], includePreview: true)
        status = try await installer.status()
        #expect(status.includePreview == true)

        try await installer.updateMuted(["s2"])
        #expect(try await installer.status().includePreview == true)

        try await installer.updateMuted(["s2"], includePreview: false)
        #expect(try await installer.status().includePreview == false)
    }

    @Test("指令完成推播:預設開;關掉後主機回報關;只改靜音不動它;可再開", arguments: kinds)
    func shellDoneFlagRoundTrips(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let installer = host.installer("aaaaaaaaaaaaaaaa")
        try await installer.install(pairing())

        var status = try await installer.status()
        #expect(status.supportsShellDone)
        #expect(status.notifyShellDone == true)

        try await installer.updateMuted(["s1"], includePreview: nil, notifyShellDone: false)
        #expect(try await installer.status().notifyShellDone == false)

        try await installer.updateMuted(["s2"])
        #expect(try await installer.status().notifyShellDone == false)

        try await installer.updateMuted(["s2"], includePreview: nil, notifyShellDone: true)
        status = try await installer.status()
        #expect(status.notifyShellDone == true)
    }

    @Test("指令完成推播:重新配對時帶出使用者目前設定(關著就維持關)", arguments: kinds)
    func reinstallCarriesShellDoneSetting(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let installer = host.installer("aaaaaaaaaaaaaaaa")
        var file = pairing()
        file.notifyShellDone = false

        try await installer.install(file)

        #expect(try await installer.status().notifyShellDone == false)
    }

    @Test("通知帶內容:安裝時就帶旗標(配對檔 preview=1)", arguments: kinds)
    func installCarriesPreviewFlag(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let installer = host.installer("aaaaaaaaaaaaaaaa")
        var file = pairing()
        file.includePreview = true

        try await installer.install(file)

        #expect(try await installer.status().includePreview == true)
    }

    @Test("舊版主機服務(沒有 push_preview):不支援,設定「通知帶內容」丟要更新主機服務,不送訊息")
    func oldHostServiceCannotSetPreview() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion))
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
        defer { Task { await connection.disconnect(); await service.stop() } }
        let installer = HostServicePushPluginInstaller(connection: connection, deviceID: PushDeviceID(rawValue: "aaaaaaaaaaaaaaaa")!)
        try await installer.install(pairing())

        let status = try await installer.status()
        #expect(status.supportsPreview == false)
        #expect(status.includePreview == nil)
        await #expect(throws: HostServiceError.self) {
            try await installer.updateMuted([], includePreview: true)
        }
        #expect(service.messages(ofType: "push.update_muted").isEmpty)
    }

    @Test("外掛被手動移除後改靜音清單：不重裝外掛", arguments: kinds)
    func updatingMutedDoesNotReinstallPlugin(kind: InstallerKind) async throws {
        let host = try await kind.makeHost()
        defer { Task { await host.stop() } }
        let installer = host.installer("aaaaaaaaaaaaaaaa")
        try await installer.install(pairing())
        try host.uninstallPluginOutsidePurrdr()

        try await installer.updateMuted(["session-1"])

        let status = try await installer.status()
        #expect(status.isPaired)
        #expect(!status.pluginInstalled)
    }
}

/// 被測的實作。
enum InstallerKind: String, CustomStringConvertible, Sendable {
    case fake
    case hostService

    var description: String { rawValue }

    func makeHost() async throws -> any PushPluginTestHost {
        switch self {
        case .fake:
            return FakePushPluginHost()
        case .hostService:
            return try await HostServicePushPluginTestHost()
        }
    }
}

/// 測試對一台主機的操作：取某支裝置的安裝介面、安排失敗、模擬使用者自己裝的外掛。
protocol PushPluginTestHost: Sendable {
    func installer(_ deviceID: String) -> any PushPluginInstalling
    func failPluginInstall(_ message: String) throws
    func installPluginOutsidePurrdr() throws
    /// 使用者在主機上手動移除外掛(配對留著)。
    func uninstallPluginOutsidePurrdr() throws
    func stop() async
}

extension PushPluginTestHost {
    func stop() async {}
}

/// 主機服務實作對 `FakeHostService`(`push.*` 的規則同主機服務)。
struct HostServicePushPluginTestHost: PushPluginTestHost {
    let service: FakeHostService
    let connection: HTTPSHostConnection

    init() async throws {
        service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion, features: ["push_preview", "push_shell_done"]))
        connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    func installer(_ deviceID: String) -> any PushPluginInstalling {
        HostServicePushPluginInstaller(connection: connection, deviceID: PushDeviceID(rawValue: deviceID)!)
    }

    func failPluginInstall(_ message: String) throws {
        service.update { $0.pushInstallFailure = message }
    }

    func installPluginOutsidePurrdr() throws { service.installPushPluginOutsidePurrdr() }

    func uninstallPluginOutsidePurrdr() throws { service.uninstallPushPluginOutsidePurrdr() }

    func stop() async {
        await connection.disconnect()
        await service.stop()
    }
}

extension FakePushPluginHost: PushPluginTestHost {
    func installer(_ deviceID: String) -> any PushPluginInstalling { installer(deviceID: PushDeviceID(rawValue: deviceID)!) }

    func failPluginInstall(_ message: String) throws { setInstallFailure(message) }

    func uninstallPluginOutsidePurrdr() throws { uninstallPluginManually() }
}
