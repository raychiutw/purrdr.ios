import Foundation
import PurrdrAgentFeatures
@testable import PurrdrFeatures
import Testing

/// 用量頁空狀態的下一步(#1267):只為「有可開的用量讀取開關且還沒開」的主機給入口;沒有就說明自動讀取並導向新增主機。
@Suite("用量頁空狀態導向")
struct UsageSetupGuideTests {
    static let studio = UUID()
    static let build = UUID()

    @Test("沒有任何主機:說明自動讀取,只有新增主機")
    func noHosts() {
        #expect(UsageSetupGuide.guide(hosts: []) == .init(message: .automatic, steps: [.addHost]))
    }

    @Test("只有範例主機:當作沒有主機")
    func onlyDemoHost() {
        #expect(UsageSetupGuide.guide(hosts: [(.demo, "Demo", true)]) == .init(message: .automatic, steps: [.addHost]))
    }

    @Test("主機只啟用 Claude Code 與 Codex(沒有開關可開):不給死路入口,說明自動讀取並導向新增主機")
    func hostsWithoutToggleGetNoDeadEnd() {
        let guide = UsageSetupGuide.guide(hosts: [(.host(Self.studio), "Studio Mac", false), (.host(Self.build), "Build Box", false)])
        #expect(guide == .init(message: .automatic, steps: [.addHost]))
    }

    @Test("只為有可開開關的已存主機列入口,依清單順序,範例主機不列")
    func onlyHostsWithToggle() {
        let guide = UsageSetupGuide.guide(hosts: [
            (.host(Self.studio), "Studio Mac", true), (.demo, "Demo", true), (.host(Self.build), "Build Box", false),
        ])
        #expect(guide == .init(message: .turnOn, steps: [.hostAgents(Self.studio, name: "Studio Mac")]))
    }

    @Test("入口的路由是那台主機的 Agent 頁(從用量頁進去深度 3)")
    func routeIsAgents() {
        #expect(UsageSetupGuide.Step.hostAgents(Self.studio, name: "Studio Mac").route == .agents(.host(Self.studio)))
        #expect(UsageSetupGuide.Step.addHost.route == .addHost)
    }
}
