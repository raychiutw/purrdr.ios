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
}

/// 畫面往 model 回報「程式自己處理捲動」(alternate screen)的接口(#922);與 `LatestJumping`(model 給畫面的狀態與動作)方向相反,分開。
@MainActor
public protocol ProgramScrollReporting: AnyObject {
    func setProgramHandlesScroll(_ handles: Bool)
}

/// Pane 終端機的捲動位置(#922,從 `TerminalChromeState` 拆出):沒有本機 scrollback,「離開最新」以送出的捲動列數累計。
/// 導覽列顯示(`TerminalChromeState`)與「回到最新」按鈕共用它。
public struct TerminalScrollPosition: Equatable, Sendable {
    public private(set) var offsetRows = 0
    private var programHandlesScroll = false

    public init() {}

    /// 往上捲過、還沒捲回來也沒打字或貼上。
    public var isAwayFromLatest: Bool { offsetRows > 0 }

    /// alternate screen 的程式(vim、less、Claude Code 的全螢幕介面)自己處理捲動:沒有 scrollback 可以離開,
    /// 不累計位移;進入時清掉先前的位移。
    public mutating func setProgramHandlesScroll(_ handles: Bool) {
        programHandlesScroll = handles
        if handles { offsetRows = 0 }
    }

    public mutating func scrolled(_ direction: TerminalInput.ScrollDirection, rows: Int) {
        guard rows > 0, !programHandlesScroll else { return }
        switch direction {
        case .up: offsetRows += rows
        case .down: offsetRows = max(0, offsetRows - rows)
        }
    }

    public mutating func returnedToLatest() { offsetRows = 0 }
}

/// 終端機畫面的導覽列顯示狀態(#920):往上捲離開最底就隱藏,點一下或捲回最底(或打字)恢復。
/// 位移本身是 `TerminalScrollPosition`(也給「回到最新」按鈕用),這裡只加上「點一下恢復」。
public struct TerminalChromeState: Equatable, Sendable {
    private var position = TerminalScrollPosition()
    private var revealedByTap = false

    public init() {}

    public var hidesNavigationBar: Bool { position.isAwayFromLatest && !revealedByTap }

    /// 離開最新(#922):點一下恢復導覽列不影響它。
    public var isAwayFromLatest: Bool { position.isAwayFromLatest }
    /// 離開最新的列數。
    public var rowsAwayFromLatest: Int { position.offsetRows }

    public mutating func setProgramHandlesScroll(_ handles: Bool) {
        position.setProgramHandlesScroll(handles)
        if handles { revealedByTap = false }
    }

    public mutating func scrolled(_ direction: TerminalInput.ScrollDirection, rows: Int) {
        guard rows > 0 else { return }
        position.scrolled(direction, rows: rows)
        if direction == .up { revealedByTap = false }
    }

    public mutating func tapped() { revealedByTap = true }

    public mutating func returnedToBottom() {
        position.returnedToLatest()
        revealedByTap = false
    }
}
