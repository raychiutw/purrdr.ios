import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 用量頁空狀態的下一步(#1267):沒有任何用量時,導向「到哪台主機的 Agent 頁開啟用量讀取」或「先新增主機」。
@Suite("用量頁空狀態導向")
struct UsageSetupGuideTests {
    static let studio = UUID()
    static let build = UUID()

    @Test("沒有任何主機:只有新增主機")
    func noHosts() {
        #expect(UsageSetupGuide.steps(hosts: []) == [.addHost])
    }

    @Test("只有範例主機:當作沒有主機,導向新增主機")
    func onlyDemoHost() {
        #expect(UsageSetupGuide.steps(hosts: [(.demo, "Demo")]) == [.addHost])
    }

    @Test("每台已存主機一個入口,依清單順序,範例主機不列")
    func oneStepPerSavedHost() {
        let steps = UsageSetupGuide.steps(hosts: [(.host(Self.studio), "Studio Mac"), (.demo, "Demo"), (.host(Self.build), "Build Box")])
        #expect(steps == [.hostAgents(Self.studio, name: "Studio Mac"), .hostAgents(Self.build, name: "Build Box")])
    }

    @Test("入口的路由是那台主機的 Agent 頁(從用量頁進去深度 3)")
    func routeIsAgents() {
        let step = UsageSetupGuide.Step.hostAgents(Self.studio, name: "Studio Mac")
        #expect(step.route == .agents(.host(Self.studio)))
        #expect(UsageSetupGuide.Step.addHost.route == .addHost)
    }
}
