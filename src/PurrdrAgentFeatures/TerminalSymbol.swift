/// 全 app 終端機圖示的唯一定義(#919):系統 SF Symbol `apple.terminal`,不再有自訂符號。
/// 未知 Agent 的列圖示是系統的 `terminal`(PurrdrCore 看不到這裡)。
public enum TerminalSymbol {
    public static let name = "apple.terminal"
}

/// 聊天頂列與終端機畫面頂列右側的切換鈕(#919):聊天畫面放「終端機」、終端機畫面放「聊天」,互相切換,不用分段控制。
public enum PaneSwitchTarget: Sendable, Equatable {
    case terminal
    case chat

    /// 按鈕上的系統符號。
    public var symbol: String {
        switch self {
        case .terminal: TerminalSymbol.name
        case .chat: "bubble.left"
        }
    }

    /// 按鈕標題(也是 VoiceOver 念的字)。
    public var title: String {
        switch self {
        case .terminal: "Terminal"
        case .chat: "Open Chat"
        }
    }

    public var identifier: String {
        switch self {
        case .terminal: "terminal.open"
        case .chat: "chat.open"
        }
    }

    /// 切過去之後,畫面頂列上對應的反向鈕。
    public var other: PaneSwitchTarget {
        self == .terminal ? .chat : .terminal
    }
}
