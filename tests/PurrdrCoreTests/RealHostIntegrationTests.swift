import Foundation
import NIOSSH
import PurrdrCore
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 對真實主機的整合測試，以環境變數開啟(預設不跑;CI 不跑)。
///
/// 不在主機上留東西:唯一的寫入是主機暫存資料夾 `purrdr-test-<亂數>`(不碰家目錄),清理放在 `RealHostCleanup`
/// (主體結束、失敗或取消都會跑),會刪資料夾、關掉長駐腳本的通道。主機指紋**必填**:沒設
/// `PURRDR_REAL_HOST_FINGERPRINT` 就略過、不連線,不信任第一次看到的金鑰。
///
/// ```bash
/// # 經 Tailscale SSH 連真的主機(要在另一台裝置上跑：Tailscale SSH 不接受同一台機器連自己的 tailnet IP)
/// # 指紋是主機上 `ssh-keygen -lf <主機公鑰檔>` 的結果(SHA256:…)
/// PURRDR_REAL_HOST=<主機> PURRDR_REAL_HOST_FINGERPRINT=<指紋> swift test --filter RealHostIntegrationTests
/// # 可選:PURRDR_REAL_HOST_SESSION=<具名 session>、PURRDR_REAL_HOST_HERDR=<herdr 路徑>
///
/// # 本機的真 herdr,經測試用 SSH 伺服器(swift-nio-ssh server)以 /bin/sh 執行
/// PURRDR_LOCAL_HERDR=1 swift test --filter RealHostIntegrationTests
/// ```
@Suite("真實主機整合測試")
struct RealHostIntegrationTests {
    static let environment = ProcessInfo.processInfo.environment

    @Test("經 Tailscale SSH:以必填的指紋 pin 連線,連線測試讀到 herdr ≥ 0.9.5(唯讀;Agent 列表走主機服務)",
          .enabled(if: RealHostGate.sshEnabled(from: environment)))
    func tailscaleSSHHost() async throws {
        let environment = Self.environment
        let endpoint = try #require(try Self.endpoint(environment["PURRDR_REAL_HOST"] ?? ""), "PURRDR_REAL_HOST 要是 user@host[:port]")
        let pin = try #require(RealHostGate.fingerprint(from: environment))
        let herdr = HerdrInstallation(path: environment["PURRDR_REAL_HOST_HERDR"] ?? "", session: environment["PURRDR_REAL_HOST_SESSION"])

        let channel = SSHHostChannel(endpoint: endpoint, hostKeyPin: pin)
        try await RealHostCleanup.run { cleanup in
            await cleanup.add { await channel.disconnect() }
            let report = try await HostProbe(channel: channel, herdr: herdr).run()
            let installed = try #require(report.herdrVersion)
            #expect(installed >= .minimumSupported)
            print("herdr \(installed) · \(report.operatingSystem)")
        }
    }

    @Test("本機真 herdr 經 SSH:連線測試走真的 swift-nio-ssh",
          .enabled(if: environment["PURRDR_LOCAL_HERDR"] != nil))
    func localHerdrOverSSH() async throws {
        // `.runLocally` 會以開發者身分跑 /bin/sh,所以用 ssh-keygen 產生的暫時金鑰、只放行這把公鑰(#695)。
        let generated = try SSHKeygen.generate(type: "ed25519")
        defer { generated.remove() }
        let key = try SSHPrivateKey(openSSH: generated.privateText)
        let authorized = try NIOSSHPublicKey(openSSHPublicKey: generated.publicKeyWithoutComment)
        let server = try await TestSSHServer.start(authentication: .publicKeys([authorized])) { _ in .runLocally }
        defer { server.stop() }
        let channel = SSHHostChannel(endpoint: server.endpoint, hostKeyPin: server.fingerprint) { .privateKey(key) }
        let herdr = HerdrInstallation()

        let report = try await HostProbe(channel: channel, herdr: herdr).run()
        let installed = try #require(report.herdrVersion)
            #expect(installed >= .minimumSupported)
        print("herdr \(installed) · \(report.operatingSystem)")
        #expect(server.snapshot.connections == 1, "連線沒有重用")
        await channel.disconnect()
    }

    static func run(_ command: String, on channel: SSHHostChannel) async throws -> String {
        let session = try await channel.execute(command)
        await session.closeStdin()
        let output = try await session.collectOutput()
        return output.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func endpoint(_ text: String) throws -> SSHEndpoint? {
        let parts = text.split(separator: "@", maxSplits: 1).map(String.init)
        guard parts.count == 2, try !parts.element(at: 0).isEmpty else { return nil }
        let hostPort = try parts.element(at: 1).split(separator: ":").map(String.init)
        guard let host = hostPort.first, !host.isEmpty else { return nil }
        let port = try hostPort.count > 1 ? Int(hostPort.element(at: 1)) ?? 22 : 22
        return try SSHEndpoint(host: host, port: port, username: parts.element(at: 0))
    }
}
