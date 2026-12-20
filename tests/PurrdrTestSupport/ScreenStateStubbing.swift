import Foundation
import PurrdrCore

/// 假主機的 `pane.screen_state` 回應(#1409):**測試替身只有這一套規則**——回覆型別與讀取紀錄(`reads`)兩個假主機共用,
/// model 測試只用它送結構化欄位(即時預覽、建議提示詞),不出現任何畫面或 Agent 原文(寫法同 `AgentControlsStub`)。
///
/// - `FakeHostConnection` 持有一個,另可用 `stub(.paneScreenState, …)` 依序消耗單次回應。
/// - `RoutingHost` 持有一個,經 `HerdrChannelConnection` 當作 `HostConnection.paneScreenState` 回出去。
public actor ScreenStateStub {
    public enum Reply: Sendable {
        case state(ReportedScreenState)
        case failure
    }

    public struct ReadFailure: Error {}

    public struct Read: Equatable, Sendable {
        public var paneID: String
        public var want: [ScreenStateItem]
    }

    /// 被問過的請求(依序)。
    public private(set) var reads: [Read] = []
    private var reply: Reply?
    /// 主機有沒有宣告 `pane_screen_state`(`hostAdvertises` 的三態;`nil` = 不知道)。
    public private(set) var advertised: Bool?
    /// 主機有沒有宣告 `pane_screen_agents_status`(同三態)。
    public private(set) var agentsStatusAdvertised: Bool?

    public init() {}

    public func set(_ reply: Reply) { self.reply = reply }

    public func set(advertised: Bool?) { self.advertised = advertised }

    public func set(agentsStatusAdvertised: Bool?) { self.agentsStatusAdvertised = agentsStatusAdvertised }

    public func set(_ state: ReportedScreenState) { reply = .state(state) }

    /// 只回有被問的項目(同主機:`want` 沒列的不在結果裡)。還沒設定回應時丟 `unsupported`。
    public func respond(paneID: String, want: [ScreenStateItem]) throws -> ReportedScreenState {
        reads.append(Read(paneID: paneID, want: want))
        guard let reply else { throw HostServiceError.unsupported("pane.screen_state") }
        switch reply {
        case .state(let state):
            return ReportedScreenState(
                agent: state.agent,
                livePreview: want.contains(.livePreview) ? state.livePreview ?? ReportedScreenReading.absent : nil,
                suggestion: want.contains(.suggestion) ? state.suggestion ?? ReportedScreenReading.absent : nil,
                agentsPane: want.contains(.agentsPane) ? state.agentsPane ?? .absent : nil,
                statusBar: want.contains(.statusBar) ? state.statusBar ?? .absent : nil)
        case .failure: throw ReadFailure()
        }
    }

    var isConfigured: Bool { reply != nil }
}

/// 有 `ScreenStateStub` 的假主機(給 `HerdrChannelConnection` 取用)。
public protocol ScreenStateStubbing: Sendable {
    var screenStateStub: ScreenStateStub { get }
}

extension ReportedScreenState {
    /// 測試用的簡寫:Claude 的畫面判讀。`agentsPane`／`statusBar` 沒給 = 畫面上沒有(`absent`)。
    public static func claude(
        livePreview: String? = nil, suggestion: String? = nil, agentsPane: ReportedAgentsPane? = nil, statusBar: ReportedStatusBar? = nil
    ) -> ReportedScreenState {
        ReportedScreenState(
            agent: "claude", livePreview: livePreview.map { .text($0) } ?? .absent, suggestion: suggestion.map { .text($0) } ?? .absent,
            agentsPane: agentsPane.map { .found($0) } ?? .absent, statusBar: statusBar.map { .found($0) } ?? .absent)
    }
}

extension ReportedAgentsPane {
    /// 5 列背景 agents(預設全在執行中)、折疊 4 列:同真實錄製畫面的形狀,但是結構化欄位。
    public static func sample(state: DelegationStatus = .running, rows count: Int = 5, hidden: Int = 4) -> ReportedAgentsPane {
        let tasks = [
            "Rerunning the import UI tests", "Running the full test suite", "Updating the export button test",
            "Running ImportScreenUITests", "Removing a duplicate identifier in SettingsFooter.swift",
        ]
        return ReportedAgentsPane(
            rows: (0..<count).map { ReportedAgentsPane.Row(id: $0, state: state, kind: "general-purpose", task: tasks[$0 % tasks.count], elapsedSeconds: 1179 + $0 * 60, tokens: 236_500) },
            hiddenCount: hidden)
    }
}

extension ReportedStatusBar {
    /// 一般的狀態列(沒有警告)與有警告的版本。
    public static let sample = ReportedStatusBar(
        lines: ["Opus 4.7 · weather-app · main", "5h 28% · 7d 12% · ctx 41% · $1.84", "⏵⏵ accept edits on (shift+tab to cycle)"],
        summary: "5h 28% · 7d 12% · ctx 41%")
    public static let sampleWithWarning = ReportedStatusBar(
        lines: ["Opus 4.7 · weather-app · main", "5h 92% · 7d 61% · ctx 88% · $6.20", "⚠ Context almost full · run /compact"],
        summary: "5h 92% · 7d 61% · ctx 88%", warning: .init(isLimit: false, text: "⚠ Context almost full · run /compact"))
}
