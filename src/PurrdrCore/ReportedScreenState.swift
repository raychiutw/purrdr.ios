import Foundation

/// 主機判讀的一項畫面內容(`pane.screen_state`):有文字、畫面上沒有、看不懂、或這個 Agent 沒有這項。
/// 判讀與去重(即時預覽已寫進對話紀錄就是 `absent`)都在主機(ADR-0037),app 只讀欄位、不看畫面文字。
public enum ReportedScreenReading: Equatable, Sendable {
    case text(String)
    /// 畫面上沒有(正常情況)。
    case absent
    /// 畫面看起來有內容但主機看不懂(不猜):app 不顯示,記診斷類別事件。
    case unknown
    /// 這個 Agent 沒有這項。
    case unsupported

    public init(_ wire: HostServiceProtocol.ScreenReading?) {
        guard let wire else { self = .absent; return }
        switch wire.state {
        case .text:
            if let text = wire.text, !text.isEmpty { self = .text(text) } else { self = .unknown }
        case .none: self = .absent
        case .unsupported: self = .unsupported
        // 不認得的狀態(較新的主機)一律當 unknown(協定只增不改)。
        case .unknown, .unrecognized: self = .unknown
        }
    }

    /// 有文字才回字串。
    public var text: String? {
        if case .text(let text) = self { text } else { nil }
    }
}

/// 要主機判讀的畫面項目(`want`)。
public enum ScreenStateItem: Sendable, Equatable, CaseIterable {
    case livePreview
    case suggestion
}

/// 一個 Pane 的畫面判讀結果(`pane.screen_state.result`);`want` 沒列的項目是 `nil`。
public struct ReportedScreenState: Equatable, Sendable {
    public var agent: String?
    public var livePreview: ReportedScreenReading?
    public var suggestion: ReportedScreenReading?

    public init(agent: String? = nil, livePreview: ReportedScreenReading? = nil, suggestion: ReportedScreenReading? = nil) {
        self.agent = agent
        self.livePreview = livePreview
        self.suggestion = suggestion
    }

    public init(_ result: HostServiceProtocol.PaneScreenStateResult) {
        self.init(
            agent: result.agent,
            livePreview: result.livePreview.map { ReportedScreenReading($0) },
            suggestion: result.suggestion.map { ReportedScreenReading($0) })
    }
}
