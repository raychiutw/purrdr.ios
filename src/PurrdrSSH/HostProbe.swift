import Foundation
import PurrdrCore

/// 儲存主機前的連線測試(只經 SSH,#783):主機 OS → 安裝的 herdr 版本(行為規格 F1.2)。
/// herdr server 與 Agent 列表不再經 SSH 的 herdr bridge 讀,由主機服務回報。
public struct HostProbe: Sendable {
    private let channel: any HostChannel
    private let herdr: HerdrInstallation
    /// 指令期限的計時(測試注入)。
    private let sleep: Sleep

    public init(
        channel: any HostChannel, herdr: HerdrInstallation,
        sleep: @escaping Sleep = Sleeping.task
    ) {
        self.channel = channel
        self.herdr = herdr
        self.sleep = sleep
    }

    public func run() async throws -> HostProbeReport {
        let operatingSystem = try await detectOperatingSystem()
        // 偵測到 Windows 之後，指令一律換成 PowerShell 方言。
        let channel = operatingSystem.channel(channel)

        let version = try await channel.collect(HerdrCommand.version(herdr), deadline: HostCommandDeadline.standard, sleep: sleep)
        // 還沒裝 herdr 不是連線失敗(#1580):連得上,之後由「還差一步」安裝。
        if version.exitCode == 127 {
            return HostProbeReport(operatingSystem: operatingSystem, herdrVersion: nil, usesCustomHerdrPath: herdr.path != HerdrInstallation().path)
        }
        guard version.exitCode == 0, let installed = HerdrVersion(version.stdoutText) else { throw HostProbeError.notHerdr }
        guard installed >= .minimumSupported else { throw HostProbeError.herdrOutdated(installed) }

        // 其餘(herdr server 在不在跑、Agent 列表)等主機服務裝好後由主機服務回報(#783);這裡只做 SSH 才做得到的檢查。
        return HostProbeReport(operatingSystem: operatingSystem, herdrVersion: installed, usesCustomHerdrPath: false)
    }

    /// 更新 herdr(使用者確認後才呼叫)。
    ///
    /// macOS／Linux 以 `update --handoff` 讓執行中的 herdr server 交接到新版;Windows 不支援 live handoff
    /// (`ping` 的 `capabilities.live_handoff` 是 `false`),只換執行檔，要使用者在主機上重啟 herdr server(行為規格 §11.1)。
    @discardableResult
    public func updateHerdr() async throws -> HerdrUpdateOutcome {
        let operatingSystem = try await detectOperatingSystem()
        let result = try await operatingSystem.channel(channel)
            .collect(HerdrCommand.update(herdr), deadline: HostCommandDeadline.download, sleep: sleep)
        guard result.exitCode == 0 else {
            let message = (result.stderr.isEmpty ? result.stdoutText : String(decoding: result.stderr, as: UTF8.self))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw HostProbeError.updateFailed(WindowsErrorText.readable(message))
        }
        return operatingSystem == .windows ? .restartServerRequired : .handedOff
    }

    private func detectOperatingSystem() async throws -> HostOperatingSystem {
        try await HostOperatingSystem.detect(on: channel, sleep: sleep)
    }
}
