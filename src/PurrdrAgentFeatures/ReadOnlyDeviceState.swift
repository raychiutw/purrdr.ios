import Observation

/// 這支裝置是否配對成唯讀(HTTPS)。三種偵測情境(輪詢讀到、回答被拒、送出被拒)都經 `observe(_:)` 切換;
/// 一旦判定為唯讀就維持(之後輪詢讀到可寫入也不解除,維持原本行為)。
public struct ReadOnlyDeviceState: Equatable, Sendable {
    public enum Signal: Equatable, Sendable {
        /// 輪詢時主機回報的唯讀狀態。
        case reported(Bool)
        /// 回答「需要你」時被主機拒絕(`readOnlyDevice`)。
        case answerRejected
        /// 送出 prompt 時被主機拒絕(`SafeSend` 的 `.notSent(.readOnlyDevice)`)。
        case sendRejected
    }

    public private(set) var isReadOnly = false

    public init(isReadOnly: Bool = false) { self.isReadOnly = isReadOnly }

    /// 主機的明確回報(總頁讀到的):以最近一次為準,可解除唯讀(例如重新配對成可寫入的權杖)。
    public mutating func replace(isReadOnly: Bool) { self.isReadOnly = isReadOnly }

    public mutating func observe(_ signal: Signal) {
        switch signal {
        case .reported(let readOnly): if readOnly { isReadOnly = true }
        case .answerRejected, .sendRejected: isReadOnly = true
        }
    }
}

/// 一台主機這支裝置的唯讀狀態(#669):聊天與主機總頁共用同一份(每台主機一個,放在 `HostState`),
/// 任一處偵測到唯讀,兩邊都切換。判定規則在 `ReadOnlyDeviceState`。
@MainActor
@Observable
public final class ReadOnlyDeviceTracker {
    public private(set) var state = ReadOnlyDeviceState()

    public init() {}

    public var isReadOnly: Bool { state.isReadOnly }

    public func observe(_ signal: ReadOnlyDeviceState.Signal) { state.observe(signal) }

    public func replace(isReadOnly: Bool) { state.replace(isReadOnly: isReadOnly) }
}
