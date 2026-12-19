#if os(macOS)
import Foundation
import PurrdrCore
import Testing

@testable import PurrdrAgentFeatures
@testable import PurrdrFeatures

/// Agent 設定單一呈現(#1148、ADR-0020 補遺):整合安裝文案的單一來源(一句狀態在 `AgentStatusLine`,#1486)。
@MainActor
@Suite("Agent 設定的呈現")
struct AgentSetupPresentationTests {
    @Test("「需要你更新主機服務」的提示文字集中在 HostServiceUpdateHint(D10)")
    func updateHintsCentralized() throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("src/PurrdrFeatures")
        for name in ["HostPushSection", "NewChatView", "TopLevelTabs", "ChangesView"] {
            let source = try String(contentsOf: dir.appendingPathComponent("\(name).swift"), encoding: .utf8)
            #expect(!source.contains("Update the host service to"), "\(name) 應改讀 HostServiceUpdateHint")
            #expect(!source.contains("Update the Purrdr host service to"), "\(name) 應改讀 HostServiceUpdateHint")
        }
        #expect(HostServiceUpdateHint.notificationsCommand.hasSuffix("Run this on the host:"))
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
