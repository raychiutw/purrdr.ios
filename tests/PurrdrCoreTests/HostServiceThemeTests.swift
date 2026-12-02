import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機主題經主機服務(#757、raychiutw/purrdr.host#155):SSH 橋接與 HTTPS 共用,不再經 SSH 讀 config.toml。
@Suite("主機主題:主機服務")
struct HostServiceThemeTests {
    private static let version = "3b1f6a5f0c1d4e9a8b7c6d5e4f30291817161514131211100f0e0d0c0b0a0908"

    private static func start(
        _ replies: [String: [String]] = [:], features: [String]? = ["herdr_theme"], readOnly: Bool = false
    ) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: "0.19.0")
        settings.features = features
        settings.usageReplies = replies
        if readOnly { settings.readOnlyTokens = ["token-ok"] }
        return try await FakeHostService.start(settings)
    }

    private static func theme(_ service: FakeHostService) -> HostServiceTheme {
        HostServiceTheme(connection: HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }))
    }

    @Test("讀主題：沒有已知版本時送 herdr_theme.read,toml 交給既有的主題解析,版本是主機回的指紋")
    func readsTheme() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let update = try await Self.theme(service).readTheme(ifChangedFrom: nil)

        guard case .changed(let theme, let version) = update else { Issue.record("應該是 changed:\(update)"); return }
        #expect(theme.name == "tokyo-night")
        #expect(version == HostFileVersion(checksum: Self.version))
        let sent = try #require(service.messages(ofType: "herdr_theme.read").first)
        #expect(sent["known_version"] == nil)
    }

    @Test("有已知版本：帶 known_version;主機回 unchanged 就不重讀")
    func skipsUnchanged() async throws {
        let service = try await Self.start([
            "herdr_theme.read": [
                #"{"type":"herdr_theme.read.result","state":"theme","unchanged":true,"version":"\#(Self.version)"}"#
            ]
        ])
        defer { Task { await service.stop() } }

        let update = try await Self.theme(service).readTheme(ifChangedFrom: HostFileVersion(checksum: Self.version))

        #expect(update == .unchanged)
        let sent = try #require(service.messages(ofType: "herdr_theme.read").first)
        #expect(sent["known_version"] as? String == Self.version)
    }

    @Test("missing、no_theme、invalid 都是預設主題，不是錯誤", arguments: ["missing", "no_theme", "invalid"])
    func defaultThemeStates(state: String) async throws {
        let service = try await Self.start([
            "herdr_theme.read": [#"{"type":"herdr_theme.read.result","state":"\#(state)","unchanged":false}"#]
        ])
        defer { Task { await service.stop() } }

        let update = try await Self.theme(service).readTheme(ifChangedFrom: nil)

        guard case .changed(let theme, _) = update else { Issue.record("應該是 changed:\(update)"); return }
        #expect(theme.name == "catppuccin")
    }

    @Test("主機服務沒宣告 herdr_theme(太舊):照實回報，不送訊息也不退回 SSH")
    func outdatedHostService() async throws {
        let service = try await Self.start(features: nil)
        defer { Task { await service.stop() } }
        let theme = Self.theme(service)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.herdrTheme, installedVersion: "0.19.0")) {
            try await theme.readTheme(ifChangedFrom: nil)
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.herdrTheme, installedVersion: "0.19.0")) { try await theme.inspect() }
        #expect(service.messages(ofType: "herdr_theme.read").isEmpty)
    }

    @Test("同意流程：status 查安裝狀態(沒有使用者名稱),install 與 remove 送對應訊息")
    func referenceLifecycle() async throws {
        let service = try await Self.start([
            "theme_reference.status": [#"{"type":"theme_reference.status.result","installed":false}"#]
        ])
        defer { Task { await service.stop() } }
        let theme = Self.theme(service)

        let inspection = try await theme.inspect()
        try await theme.install()
        try await theme.restore()

        #expect(inspection == HostThemeInspection(user: nil, isInstalled: false))
        #expect(service.messages(ofType: "theme_reference.status").count == 1)
        #expect(service.messages(ofType: "theme_reference.install").count == 1)
        #expect(service.messages(ofType: "theme_reference.remove").count == 1)
    }

    @Test("唯讀裝置不能安裝參考檔:照實回報")
    func readOnlyDeviceCannotInstall() async throws {
        let service = try await Self.start(readOnly: true)
        defer { Task { await service.stop() } }
        let theme = Self.theme(service)

        await #expect(throws: HostServiceError.readOnlyDevice) { try await theme.install() }
    }
}
