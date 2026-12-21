import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 「安裝主機服務」頁的說明(#835,spec #833):指令做什麼、選單與憑證同意、進階自訂設定。只驗說明步驟的外部內容。
@MainActor
@Suite("新增主機引導：安裝說明")
struct AddHostGuideInstallHelpTests {
    static let base = "https://github.com/raychiutw/purrdr.host/releases/latest/download/"

    static func installModel(_ system: HostOperatingSystem) async throws -> AddHostGuideModel {
        let model = try await AddHostGuideHTTPSTests.rig().model
        AddHostGuideHTTPSTests.atInstall(model, system: system)
        return model
    }

    static func allTexts(_ instructions: [AddHostGuideInstruction]) -> [String] {
        instructions.flatMap { [$0.text] + allTexts($0.details) }
    }

    static func allCommands(_ instructions: [AddHostGuideInstruction]) -> [String] {
        instructions.flatMap { ($0.command.map { [$0] } ?? []) + allCommands($0.details) }
    }

    static func joined(_ instructions: [AddHostGuideInstruction]) -> String {
        allTexts(instructions).joined(separator: "\n")
    }

    @Test("安裝頁說明指令做什麼、不需要管理員或 sudo")
    func explainsWhatTheCommandDoes() async throws {
        let text = Self.joined(try await Self.installModel(.macOS).installInstructions)
        for keyword in ["purrdr command", "automatic updates", "administrator", "sudo"] {
            #expect(text.contains(keyword), "缺少「\(keyword)」")
        }
    }

    @Test("macOS／Linux 用 Terminal 與 curl 指令,Windows 用 PowerShell 與 irm 指令")
    func terminalNameFollowsSystem() async throws {
        for system in [HostOperatingSystem.macOS, .linux] {
            let instructions = try await Self.installModel(system).installInstructions
            #expect(instructions.contains { $0.text.contains("Terminal") && $0.command == "curl -fsSL \(Self.base)install.sh | sh" })
        }
        let windows = try await Self.installModel(.windows).installInstructions
        #expect(windows.contains { $0.text.contains("PowerShell") && $0.command == "irm \(Self.base)install.ps1 | iex" })
    }

    @Test("說明執行後的選單;安裝不碰 Tailscale,所以不提 Tailscale Serve,憑證同意只放在 purrdr tailscale set 那一句")
    func explainsMenuWithoutTailscaleInstall() async throws {
        let instructions = try await Self.installModel(.macOS).installInstructions
        let text = Self.joined(instructions)
        for keyword in ["Cancel", "Customize"] {
            #expect(text.contains(keyword), "缺少「\(keyword)」")
        }
        #expect(!text.contains("Tailscale Serve"))
        let outsideTailscaleSet = Self.joined(instructions.filter { !$0.text.contains("purrdr tailscale set") })
        #expect(!outsideTailscaleSet.contains("Certificate Transparency"))
        #expect(!outsideTailscaleSet.contains("studio.tail1234.ts.net"))
    }

    @Test("進階區是可收合的:有標題,頂層只有它帶子項目,頂層指令仍只有一行安裝指令")
    func advancedSectionIsCollapsible() async throws {
        let instructions = try await Self.installModel(.macOS).installInstructions
        let advanced = instructions.filter { !$0.details.isEmpty }
        #expect(advanced.count == 1)
        #expect(advanced.first?.detailsTitle?.contains("Advanced") == true)
        #expect(instructions.compactMap(\.command) == ["curl -fsSL \(Self.base)install.sh | sh"])
    }

    @Test("進階區列出 herdr session、自動更新、PATH 選項;安裝不碰 Tailscale,不列 HTTPS 埠與 Tailscale 開關,改指到 purrdr tailscale set")
    func advancedListsInstallOptionsWithoutTailscale() async throws {
        let advanced = try await Self.installModel(.macOS).installInstructions.flatMap(\.details)
        let commands = advanced.compactMap(\.command)
        for option in ["--session <name>", "--auto-update", "--no-auto-update", "--path", "--no-path"] {
            #expect(commands.contains(option), "缺少可拷貝的「\(option)」")
        }
        for removed in ["--https-port <port>", "--tailscale", "--no-tailscale"] {
            #expect(!commands.contains(removed), "不該再列「\(removed)」")
        }
        let text = Self.joined(advanced) + commands.joined(separator: "\n")
        for hidden in ["--json", "--yes", "--port ", "PURRDR_TAILSCALE", "PURRDR_HTTPS_PORT"] {
            #expect(!text.contains(hidden), "不該出現「\(hidden)」")
        }
        #expect(commands.contains("purrdr tailscale set --https-port <port>"))
    }

    @Test("進階選項的說明只講用途,選項寫成獨立可拷貝的指令")
    func advancedOptionTextHasNoFlags() async throws {
        let advanced = try await Self.installModel(.macOS).installInstructions.flatMap(\.details)
        for instruction in advanced where instruction.command?.hasPrefix("--") == true {
            #expect(!instruction.text.contains("--"), "說明夾了選項:\(instruction.text)")
            #expect(!instruction.text.contains("PURRDR_"), "說明夾了環境變數:\(instruction.text)")
        }
    }

    @Test("macOS／Linux 的帶選項寫法:sh -s -- 與 sh 前放環境變數")
    func unixOptionForms() async throws {
        for system in [HostOperatingSystem.macOS, .linux] {
            let commands = Self.allCommands(try await Self.installModel(system).installInstructions)
            #expect(commands.contains("curl -fsSL \(Self.base)install.sh | sh -s -- --session work"))
            #expect(commands.contains("curl -fsSL \(Self.base)install.sh | PURRDR_SESSION=work sh -s --"))
        }
    }

    @Test("Windows 的帶選項寫法:scriptblock 與 $env:PURRDR_*,並說明 irm | iex 不能帶選項")
    func windowsOptionForms() async throws {
        let instructions = try await Self.installModel(.windows).installInstructions
        let commands = Self.allCommands(instructions)
        #expect(commands.contains("& ([scriptblock]::Create((irm \(Self.base)install.ps1))) --session work"))
        #expect(commands.contains("$env:PURRDR_SESSION='work'; irm \(Self.base)install.ps1 | iex"))
        #expect(Self.joined(instructions).contains("cannot take options"))
    }

    @Test("進階區附官網完整安裝選項連結")
    func advancedLinksToWebsiteInstallOptions() async throws {
        let instructions = try await Self.installModel(.macOS).installInstructions
        let links = instructions.flatMap { [$0.link] + $0.details.map(\.link) }.compactMap { $0 }
        #expect(links.contains(URL(string: "https://raychiutw.github.io/purrdr/host-service/#install-options")!))
    }
}
