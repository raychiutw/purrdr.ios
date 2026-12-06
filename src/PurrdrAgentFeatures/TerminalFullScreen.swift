import Foundation
import PurrdrCore

/// 終端機頂列的 Agent 狀態副標題(#920):「Working · 1m 43s」。
/// 狀態字與列表、聊天標題列同一個來源(`AgentStatus.title`);離線不是 Agent 狀態,另外處理。
/// 只依輸入推導;連線狀態不是 Agent 狀態,由畫面在還沒連上時改用連線文字。
public enum TerminalAgentSubtitle {
    public static func text(header: ConversationHeader, workingSeconds: Int?) -> String {
        guard let status = header.agentStatus else { return String(localized: "Offline") }
        let word = String(localized: status.title)
        guard status == .working, let workingSeconds else { return word }
        return word + " · " + WorkingElapsed.text(seconds: workingSeconds)
    }
}

/// 可以因為往上捲而隱藏導覽列的終端機 model(#920):只有 Pane 終端機;登入 Shell 在本機捲,不實作它。
@MainActor
public protocol NavigationBarHiding: AnyObject {
    var hidesNavigationBar: Bool { get }
    /// 點一下恢復導覽列。
    func revealNavigationBar()
}

/// 可以「回到最新」的終端機 model(#922):只有 Pane 終端機;登入 Shell 在本機捲,模擬器自己處理。
@MainActor
public protocol LatestJumping: AnyObject {
    var isAwayFromLatest: Bool { get }
    func jumpToLatest()
    /// 畫面回報目前是不是 alternate screen(程式自己處理捲動)。
    func setProgramHandlesScroll(_ handles: Bool)
}

/// 終端機畫面的導覽列顯示狀態(#920):往上捲離開最底就隱藏,點一下或捲回最底(或打字)恢復。
/// Pane 終端機沒有本機 scrollback,「最底」以送出的捲動列數累計。
public struct TerminalChromeState: Equatable, Sendable {
    private var offsetRows = 0
    private var revealedByTap = false
    private var programHandlesScroll = false

    public init() {}

    public var hidesNavigationBar: Bool { offsetRows > 0 && !revealedByTap }

    /// 離開最新(#922):往上捲過、還沒捲回來也沒打字。「回到最新」按鈕依它顯示;點一下恢復導覽列不影響它。
    public var isAwayFromLatest: Bool { offsetRows > 0 }
    /// 離開最新的列數(回到最新時一次往下送這麼多列)。
    public var rowsAwayFromLatest: Int { offsetRows }

    /// alternate screen 的程式(vim、less、Claude Code 的全螢幕介面)自己處理捲動:沒有 scrollback 可以離開,
    /// 不累計位移(也就不顯示按鈕、不隱藏導覽列);進入時清掉先前的位移。
    public mutating func setProgramHandlesScroll(_ handles: Bool) {
        programHandlesScroll = handles
        if handles { returnedToBottom() }
    }

    public mutating func scrolled(_ direction: TerminalInput.ScrollDirection, rows: Int) {
        guard rows > 0, !programHandlesScroll else { return }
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
