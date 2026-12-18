import Foundation
import PurrdrCore
import PurrdrSSH

// 用 `Process` 在本機跑 shell,只在 macOS(`swift test`)提供。
#if os(macOS)

/// 把 `herdr remote-api-bridge` 交給假主機(回放錄製的 herdr 回應)、其他指令交給 `LocalShellHost`
/// (在本機對真實檔案跑對話紀錄腳本)的主機通道。畫面 model 的測試用它，一次走完 herdr 與對話紀錄兩條路。
public actor RoutingHost: HostChannel, AgentControlsStubbing, ScreenStateStubbing {
    public let bridge: FakeHost
    public let shell: LocalShellHost
    /// 交給 shell 的指令，依執行順序。
    public private(set) var shellCommands: [String] = []

    /// 聊天通道(`ShellConversationConnection`)讀過的預覽,每次一個 key 清單,依讀取順序。
    public private(set) var previewReads: [[String]] = []

    public nonisolated let agentControlsStub = AgentControlsStub()
    public nonisolated let screenStateStub = ScreenStateStub()

    public func setAgentControls(_ reply: AgentControlsStub.Reply) async { await agentControlsStub.set(reply) }

    public func setAgentControls(_ controls: ReportedAgentControls) async { await agentControlsStub.set(controls) }

    public func setAdvertisesUltracode(_ value: Bool?) async { await agentControlsStub.setAdvertisesUltracode(value) }

    public func setAgentControlsSwitch(_ reply: AgentControlsStub.SwitchReply) async { await agentControlsStub.setSwitch(reply) }

    /// 送出的 `agent.controls.switch`(依序)。
    public var agentControlSwitches: [AgentControlsStub.SwitchCall] { get async { await agentControlsStub.switches } }

    /// 主機被問過幾次 `agent.controls`(依序記 pane id)。
    public var agentControlsReads: [String] { get async { await agentControlsStub.reads } }

    /// 對話紀錄定位(測試替身在家目錄找檔案,算一次「主機指令」以便斷言定位次數)。
    public func noteLocate() {
        shellCommands.append("locate")
    }

    public func notePreviewRead(keys: [String]) {
        previewReads.append(keys)
    }

    public init(bridge: FakeHost = FakeHost(), shell: LocalShellHost) {
        self.bridge = bridge
        self.shell = shell
    }

    public func execute(_ command: String) async throws -> any ExecSession {
        if command.hasSuffix(" remote-api-bridge") {
            return try await bridge.execute(command)
        }
        shellCommands.append(command)
        return try await shell.execute(command)
    }

    public func openPTY(_ request: PTYRequest) async throws -> any PTYSession {
        try await bridge.openPTY(request)
    }
}

#endif
