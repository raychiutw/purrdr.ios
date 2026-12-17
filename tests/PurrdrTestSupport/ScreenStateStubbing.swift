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
        /// 主機沒宣告 `pane_screen_state`。
        case updateRequired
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

    public init() {}

    public func set(_ reply: Reply) { self.reply = reply }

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
                suggestion: want.contains(.suggestion) ? state.suggestion ?? ReportedScreenReading.absent : nil)
        case .updateRequired: throw HostServiceError.hostServiceUpdateRequired(.paneScreenState, installedVersion: "0.24.0")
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
    /// 測試用的簡寫:Claude 的畫面判讀。
    public static func claude(livePreview: String? = nil, suggestion: String? = nil) -> ReportedScreenState {
        ReportedScreenState(
            agent: "claude", livePreview: livePreview.map { .text($0) } ?? .absent, suggestion: suggestion.map { .text($0) } ?? .absent)
    }
}
