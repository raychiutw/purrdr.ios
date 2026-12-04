import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導 Tailscale SSH 路徑(#836,spec #833):macOS 與 Linux 的「讓主機接受連線」說明分開。
@MainActor
@Suite("新增主機引導:Tailscale SSH 說明", .timeLimit(.minutes(1)))
struct AddHostGuideTailscaleSSHTests {
    static func instructions(for system: HostOperatingSystem) -> [AddHostGuideInstruction] {
        let model = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)
        AddHostGuideModelTests.atEnable(model, system: system)
        return model.enableInstructions
    }

    static func links(_ instructions: [AddHostGuideInstruction]) -> [String] {
        instructions.compactMap { $0.link?.absoluteString }
    }

    @Test("macOS:要用開源 tailscaled 版本,附 Homebrew 三步與兩個官方連結,不連一般下載頁")
    func macOSUsesOpenSourceTailscaled() {
        let steps = Self.instructions(for: .macOS)
        let texts = steps.map(\.text).joined(separator: "\n")
        let commands = steps.compactMap(\.command)
        #expect(texts.contains("tailscaled"))
        #expect(texts.contains("Standalone"))
        #expect(texts.contains("App Store"))
        #expect(commands.contains("brew install --formula tailscale"))
        #expect(commands.contains("sudo brew services start tailscale"))
        #expect(commands.contains("sudo tailscale up"))
        let links = Self.links(steps)
        #expect(links.contains("https://tailscale.com/kb/1065/macos-variants"))
        #expect(links.contains("https://github.com/tailscale/tailscale/wiki/Tailscaled-on-macOS"))
        #expect(!links.contains("https://tailscale.com/download"))
    }

    @Test("Linux:給官方 Linux 下載頁,不帶 Homebrew 步驟")
    func linuxUsesOfficialLinuxInstall() {
        let steps = Self.instructions(for: .linux)
        let links = Self.links(steps)
        #expect(links.contains("https://tailscale.com/download/linux"))
        #expect(!links.contains("https://tailscale.com/download"))
        #expect(!steps.compactMap(\.command).contains { $0.contains("brew") })
    }

    @Test("macOS 與 Linux 都有 sudo tailscale set --ssh、存取規則與 check mode 說明和 KB 1193 連結")
    func sharedEnableAndAccessRules() {
        for system in [HostOperatingSystem.macOS, .linux] {
            let steps = Self.instructions(for: system)
            let texts = steps.map(\.text).joined(separator: "\n")
            #expect(steps.compactMap(\.command).contains("sudo tailscale set --ssh"))
            #expect(texts.contains("policy file"))
            #expect(texts.contains("check mode"))
            #expect(Self.links(steps).contains("https://tailscale.com/kb/1193/tailscale-ssh"))
        }
    }

    @Test("macOS 的說明提醒要先結束並移除 GUI 版")
    func macOSMentionsRemovingGUIVariant() {
        let texts = Self.instructions(for: .macOS).map(\.text).joined(separator: "\n")
        #expect(texts.contains("Quit and remove"))
    }

    @Test("Linux 的安裝步驟說要先開終端機")
    func linuxInstallStepMentionsTerminal() {
        let texts = Self.instructions(for: .linux).map(\.text).joined(separator: "\n")
        #expect(texts.contains("terminal"))
    }

    @Test("macOS 的 brew 指令前有 Homebrew 步驟與 brew.sh 連結")
    func macOSMentionsHomebrewFirst() throws {
        let steps = Self.instructions(for: .macOS)
        let homebrewIndex = try #require(steps.firstIndex { $0.link?.absoluteString == "https://brew.sh" })
        let brewCommandIndex = try #require(steps.firstIndex { $0.command == "brew install --formula tailscale" })
        #expect(homebrewIndex < brewCommandIndex)
        #expect(steps[homebrewIndex].text.contains("Homebrew"))
    }

    @Test("Windows 的可選 SSH 方式仍然只有 SSH")
    func windowsStillOnlyNativeSSH() {
        let model = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)
        model.choose(.windows)
        model.choose(.ssh)
        #expect(model.availableSSHMethods == [.native])
    }
}
