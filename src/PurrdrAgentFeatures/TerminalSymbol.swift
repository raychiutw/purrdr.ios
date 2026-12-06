import Foundation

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

    /// 按鈕標題(也是 VoiceOver 念的字):畫面直接用它(`Text(target.title)`),不在 view 裡再寫一份。
    public var title: LocalizedStringResource {
        switch self {
        case .terminal: LocalizedStringResource("Terminal")
        case .chat: LocalizedStringResource("Chat")
        }
    }

    public var identifier: String {
        switch self {
        case .terminal: "terminal.open"
        case .chat: "chat.open"
        }
    }

}
