import Foundation
import PurrdrCore

/// 終端機頂列的 Agent 狀態副標題(#920):「Working · 1m 43s」。
/// 只依輸入推導;連線狀態不是 Agent 狀態,由畫面在還沒連上時改用連線文字。
public enum TerminalAgentSubtitle {
    public static func text(status: ConversationHeader.Status, workingSeconds: Int?) -> String {
        switch status {
        case .working:
            guard let workingSeconds else { return String(localized: "Working") }
            return String(localized: "Working") + " · " + WorkingElapsed.text(seconds: workingSeconds)
        case .needsYou: return String(localized: "Needs You")
        case .done: return String(localized: "Done")
        case .online: return String(localized: "Idle")
        case .offline: return String(localized: "Offline")
        }
    }
}

/// 終端機畫面的導覽列顯示狀態(#920):往上捲離開最底就隱藏,點一下或捲回最底(或打字)恢復。
/// Pane 終端機沒有本機 scrollback,「最底」以送出的捲動列數累計。
public struct TerminalChromeState: Equatable, Sendable {
    private var offsetRows = 0
    private var revealedByTap = false

    public init() {}

    public var hidesNavigationBar: Bool { offsetRows > 0 && !revealedByTap }

    public mutating func scrolled(_ direction: TerminalInput.ScrollDirection, rows: Int) {
        guard rows > 0 else { return }
        switch direction {
        case .up:
            offsetRows += rows
            revealedByTap = false
        case .down:
            offsetRows = max(0, offsetRows - rows)
        }
    }

    public mutating func tapped() { revealedByTap = true }

    public mutating func returnedToBottom() {
        offsetRows = 0
        revealedByTap = false
    }
}
