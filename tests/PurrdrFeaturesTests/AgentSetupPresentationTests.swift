#if os(macOS)
import Foundation
import PurrdrCore
import Testing

@testable import PurrdrAgentFeatures
@testable import PurrdrFeatures

/// Agent 設定單一呈現(#1148、ADR-0020 補遺):列表列的「需要設定」判斷與整合安裝文案的單一來源。
@MainActor
@Suite("Agent 設定的呈現")
struct AgentSetupPresentationTests {
    func row(enabled: Bool, detection: HostAgentSettingsModel.Detection) -> HostAgentSettingsModel.Row {
        .init(agent: .claude, name: "Claude Code", isEnabled: enabled, detection: detection)
    }

    @Test("已啟用、偵測到且整合沒裝或失敗,列表列標示需要設定")
    func needsSetupWhenEnabledDetectedAndMissing() {
        let failure = AgentIntegrationFailure(reason: .other, detail: nil, manualCommand: "herdr integration install claude")
        for status in [AgentIntegrationStatus.needsInstall, .failed(failure)] {
            #expect(AgentSetupPresentation.needsSetup(row(enabled: true, detection: .detected), status: status))
        }
    }

    @Test("沒啟用、沒偵測到、還在偵測、整合已是最新或讀不到時不標示")
    func otherCasesDoNotFlag() {
        #expect(!AgentSetupPresentation.needsSetup(row(enabled: false, detection: .detected), status: .needsInstall))
        #expect(!AgentSetupPresentation.needsSetup(row(enabled: true, detection: .notDetected), status: .needsInstall))
        #expect(!AgentSetupPresentation.needsSetup(row(enabled: true, detection: .checking), status: .needsInstall))
        #expect(!AgentSetupPresentation.needsSetup(row(enabled: true, detection: .detected), status: .fine))
        #expect(!AgentSetupPresentation.needsSetup(row(enabled: true, detection: .detected), status: .unknown))
        #expect(!AgentSetupPresentation.needsSetup(row(enabled: true, detection: .detected), status: .installing))
    }

    @Test("沒偵測到或已停用的列有徽章,需要設定優先(W2)")
    func badges() {
        let failure = AgentIntegrationFailure(reason: .other, detail: nil, manualCommand: "x")
        #expect(AgentSetupPresentation.badge(row(enabled: true, detection: .detected), status: .needsInstall) == .needsSetup)
        #expect(AgentSetupPresentation.badge(row(enabled: true, detection: .detected), status: .failed(failure)) == .needsSetup)
        #expect(AgentSetupPresentation.badge(row(enabled: true, detection: .notDetected), status: .needsInstall) == .notDetected)
        #expect(AgentSetupPresentation.badge(row(enabled: false, detection: .notDetected), status: nil) == .notDetected)
        #expect(AgentSetupPresentation.badge(row(enabled: false, detection: .detected), status: .needsInstall) == .turnedOff)
        #expect(AgentSetupPresentation.badge(row(enabled: false, detection: .checking), status: nil) == .turnedOff)
        #expect(AgentSetupPresentation.badge(row(enabled: true, detection: .detected), status: .fine) == nil)
        #expect(AgentSetupPresentation.badge(row(enabled: true, detection: .checking), status: nil) == nil)
    }

    @Test("「需要你更新主機服務」的提示文字集中在 HostServiceUpdateHint(D10)")
    func updateHintsCentralized() throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("src/PurrdrFeatures")
        for name in ["CodexPaneTitleSection", "AntigravityHooksSection", "HostPushSection", "NewChatView", "TopLevelTabs", "ChangesView"] {
            let source = try String(contentsOf: dir.appendingPathComponent("\(name).swift"), encoding: .utf8)
            #expect(!source.contains("Update the host service to"), "\(name) 應改讀 HostServiceUpdateHint")
            #expect(!source.contains("Update the Purrdr host service to"), "\(name) 應改讀 HostServiceUpdateHint")
        }
        #expect(HostServiceUpdateHint.notificationsCommand.hasSuffix("Run this on the host:"))
        #expect(HostServiceUpdateHint.codexTitleCommand.hasSuffix("Run this on the host:"))
    }

    @Test("整合安裝文案集中在 AgentIntegrationCopy:三種情境各有說明,標題共用")
    func copyIsCentralized() {
        let chat = AgentIntegrationCopy.explanation(.chatUnreadable, agentName: "Claude Code", canInstall: true)
        let answer = AgentIntegrationCopy.explanation(.terminalAnswer, agentName: "Claude Code", canInstall: true)
        let settings = AgentIntegrationCopy.explanation(.settings, agentName: "Claude Code", canInstall: true)
        #expect(Set([chat, answer, settings]).count == 3)
        #expect(chat.contains("Claude Code") && answer.contains("Claude Code") && settings.contains("Claude Code"))
        #expect(AgentIntegrationCopy.explanation(.settings, agentName: "Claude Code", canInstall: false).contains("only look"))
        #expect(AgentIntegrationCopy.setUpTitle(agentName: "Codex") == "Set Up Codex")
    }

    @Test("畫面檔不再自己寫整合安裝文案:三個元件都改讀 AgentIntegrationCopy")
    func viewsUseCopy() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("src/PurrdrFeatures/AgentIntegrationViews.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        for literal in ["Purrdr can’t show this chat yet", "Needs setup to show its chats", "To answer questions here, allow Purrdr"] {
            #expect(!source.contains(literal), "\(literal) 應只在 AgentIntegrationCopy")
        }
    }
}
#endif
