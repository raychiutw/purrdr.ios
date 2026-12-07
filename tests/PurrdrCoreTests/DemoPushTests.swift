import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機的推播外掛(#246):UI 測試在主機頁開通知時,主機端的安裝與配對只在記憶體。
/// 與真主機同一條路:主機服務的 `push.*`(#783,不再經 SSH 的 `herdr plugin`)。
@Suite("Demo 主機推播", .timeLimit(.minutes(1)))
struct DemoPushTests {
    static func push(_ host: DemoHost, device: String = "uitesting") -> HostServicePushPluginInstaller {
        HostServicePushPluginInstaller(
            connection: HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" }),
            deviceID: PushDeviceID(rawValue: device)!)
    }

    static let file = PushPairingFile(endpoint: URL(string: "https://backend.invalid/v1/push")!, key: .generate(), muted: [])

    @Test("一開始沒有外掛也沒有配對")
    func startsWithoutPlugin() async throws {
        let status = try await Self.push(DemoHost()).status()

        #expect(!status.pluginInstalled)
        #expect(!status.isPaired)
    }

    @Test("配對後外掛已安裝、這支裝置已配對;另一支裝置看得到它")
    func pairingInstallsPlugin() async throws {
        let host = DemoHost()

        try await Self.push(host).install(Self.file)

        let status = try await Self.push(host).status()
        #expect(status.pluginInstalled)
        #expect(status.isPaired)
        let other = try await Self.push(host, device: "other").status()
        #expect(!other.isPaired)
        #expect(other.otherPairedDevices == 1)
    }

    @Test("指令完成推播:預設開,可關可再開;重新配對帶出目前設定")
    func shellDoneFlag() async throws {
        let host = DemoHost()
        try await Self.push(host).install(Self.file)
        var status = try await Self.push(host).status()
        #expect(status.supportsShellDone)
        #expect(status.notifyShellDone == true)

        try await Self.push(host).updateMuted([], includePreview: nil, notifyShellDone: false)
        #expect(try await Self.push(host).status().notifyShellDone == false)

        var off = Self.file
        off.notifyShellDone = false
        try await Self.push(host).install(off)
        status = try await Self.push(host).status()
        #expect(status.notifyShellDone == false)

        try await Self.push(host).updateMuted([], includePreview: nil, notifyShellDone: true)
        #expect(try await Self.push(host).status().notifyShellDone == true)
    }

    @Test("移除最後一支裝置的配對:外掛一起移除;沒配對時改靜音回「沒有配對」")
    func removingLastPairingRemovesPlugin() async throws {
        let host = DemoHost()
        try await Self.push(host).install(Self.file)
        try await Self.push(host).updateMuted(["w1:p1"])

        try await Self.push(host).remove()

        let status = try await Self.push(host).status()
        #expect(!status.pluginInstalled)
        #expect(!status.isPaired)
        await #expect(throws: PushPluginError.notPaired) { try await Self.push(host).updateMuted([]) }
    }
}
