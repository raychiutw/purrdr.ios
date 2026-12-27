import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// shell 指令完成推播可單獨關閉(purrdr.host#246):配對檔的 `shell_done=off`、主機服務訊息的 `notify_shell_done`。
@Suite("shell 指令完成推播:配對檔與訊息")
struct PushShellDoneTests {
    static let endpoint = URL(string: "https://backend.test/v1/push")!
    static let deviceID = PushDeviceID(rawValue: "aaaaaaaaaaaaaaaa")!

    private static func start(features: [String]?) async throws -> FakeHostService {
        try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion, features: features))
    }

    private static func installer(_ service: FakeHostService) -> HostServicePushPluginInstaller {
        HostServicePushPluginInstaller(connection: HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }), deviceID: deviceID)
    }

    @Test("配對檔:預設開、不寫行;關閉才多一行 shell_done=off;讀得回來")
    func pairingFileShellDoneLine() throws {
        let on = PushPairingFile(endpoint: Self.endpoint, key: .generate())
        var off = on
        off.notifyShellDone = false

        #expect(on.notifyShellDone)
        #expect(!String(decoding: on.contents, as: UTF8.self).contains("shell_done"))
        #expect(String(decoding: off.contents, as: UTF8.self).contains("shell_done=off\n"))
        #expect(PushPairingFile(contents: off.contents)?.notifyShellDone == false)
        #expect(PushPairingFile(contents: on.contents)?.notifyShellDone == true)
    }

    @Test("主機有 push_shell_done:安裝一律明確帶出目前設定(開與關都帶)")
    func installAlwaysCarriesTheSetting() async throws {
        let service = try await Self.start(features: ["push_shell_done"])
        defer { Task { await service.stop() } }
        var file = PushPairingFile(endpoint: Self.endpoint, key: .generate())

        try await Self.installer(service).install(file)
        file.notifyShellDone = false
        try await Self.installer(service).install(file)

        let sent = service.messages(ofType: "push.install")
        #expect(try (sent.element(at: 0)["pairing"] as? [String: Any])?["notify_shell_done"] as? Bool == true)
        #expect(try (sent.element(at: 1)["pairing"] as? [String: Any])?["notify_shell_done"] as? Bool == false)
    }

    @Test("主機沒有旗標:安裝不帶欄位;要關閉就丟要更新主機服務,什麼都不送")
    func oldHostDoesNotGetTheField() async throws {
        let service = try await Self.start(features: [])
        defer { Task { await service.stop() } }
        var file = PushPairingFile(endpoint: Self.endpoint, key: .generate())

        try await Self.installer(service).install(file)
        file.notifyShellDone = false
        await #expect(throws: HostServiceError.self) { try await Self.installer(service).install(file) }

        let sent = service.messages(ofType: "push.install")
        #expect(sent.count == 1)
        #expect(try (sent.element(at: 0)["pairing"] as? [String: Any])?["notify_shell_done"] == nil)
    }

    @Test("改設定送 push.update_muted 帶 notify_shell_done;不指定就不帶(主機保留原值)")
    func updateMutedCarriesOrOmits() async throws {
        let service = try await Self.start(features: ["push_shell_done"])
        defer { Task { await service.stop() } }
        let installer = Self.installer(service)
        try await installer.install(PushPairingFile(endpoint: Self.endpoint, key: .generate()))

        try await installer.updateMuted(["s1"], includePreview: nil, notifyShellDone: false)
        try await installer.updateMuted(["s1"])

        let sent = service.messages(ofType: "push.update_muted")
        #expect(try sent.element(at: 0)["notify_shell_done"] as? Bool == false)
        #expect(try sent.element(at: 1)["notify_shell_done"] == nil)
        #expect(try await installer.status().notifyShellDone == false)
    }

    @Test("狀態讀回:有旗標才支援並回報;沒有配對時是 nil;舊主機不支援")
    func statusReadsBack() async throws {
        let service = try await Self.start(features: ["push_shell_done"])
        defer { Task { await service.stop() } }
        let installer = Self.installer(service)

        var status = try await installer.status()
        #expect(status.supportsShellDone)
        #expect(status.notifyShellDone == nil)

        try await installer.install(PushPairingFile(endpoint: Self.endpoint, key: .generate()))
        status = try await installer.status()
        #expect(status.notifyShellDone == true)

        let old = try await Self.start(features: [])
        defer { Task { await old.stop() } }
        try await Self.installer(old).install(PushPairingFile(endpoint: Self.endpoint, key: .generate()))
        status = try await Self.installer(old).status()
        #expect(!status.supportsShellDone)
        #expect(status.notifyShellDone == nil)
    }

    @Test("舊主機:設定 notify_shell_done 丟要更新主機服務,不送訊息")
    func oldHostCannotUpdate() async throws {
        let service = try await Self.start(features: [])
        defer { Task { await service.stop() } }
        let installer = Self.installer(service)
        try await installer.install(PushPairingFile(endpoint: Self.endpoint, key: .generate()))

        await #expect(throws: HostServiceError.self) {
            try await installer.updateMuted([], includePreview: nil, notifyShellDone: false)
        }
        #expect(service.messages(ofType: "push.update_muted").isEmpty)
    }
}
