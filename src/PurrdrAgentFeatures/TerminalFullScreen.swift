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

/// 有 Claude Code 狀態列收起／展開的終端機 model(#931):只有 Pane 終端機。狀態列由主機判讀,model 自己定時問。
@MainActor
public protocol StatusBarHosting: AnyObject {
    var statusBar: ReportedStatusBar? { get }
    var isStatusBarExpanded: Bool { get }
    func toggleStatusBar()
    /// 手機上隱藏 CLI 自己畫的狀態列(#1378):開關、有沒有可隱藏的內容、最底要略過幾列。
    var hidesCLIStatusBar: Bool { get }
    var offersHidingCLIStatusBar: Bool { get }
    var hiddenBottomRows: Int { get }
    func setHidesCLIStatusBar(_ hides: Bool)
}

/// 畫面往 model 回報「程式自己處理捲動」(alternate screen)的接口(#922);與 `LatestJumping`(model 給畫面的狀態與動作)方向相反,分開。
@MainActor
public protocol ProgramScrollReporting: AnyObject {
    func setProgramHandlesScroll(_ handles: Bool)
}

/// 畫面登記「重播」的畫法(#1071):重播要以重播的格數餵進模擬器、再還原成手機的格數(Pane 終端機與登入 Shell 共用)。
@MainActor
public protocol TerminalReplayRendering: AnyObject {
    /// 畫面登記重播的畫法(以重播的格數餵);沒登記時重播以 bytes 交給一般的輸出回呼。
    func attachReplayRenderer(_ renderer: @escaping (TerminalReplay) -> Void)
}

/// 畫面往 model 回報「本機 scrollback 位置」並登記「捲到最底」的接口(#902):主機認得重播的 Pane 終端機。
@MainActor
public protocol LocalScrollReporting: TerminalReplayRendering {
    func setLocalScrollOffset(rows: Int)
    func attachLocalScroller(_ scroller: @escaping () -> Void)
    /// 實體鍵盤 Page Up/Down 要捲本機緩衝(本機捲動中);否則交給 herdr。
    var scrollsPagesLocally: Bool { get }
}

/// 「已到最早的記錄」(#1377):本機 scrollback 捲到最頂,再往上沒有更早的內容。只有 Pane 終端機;
/// 主機保存的歷史有上限(只存開過終端機串流的 Pane、有記憶體預算),使用者要知道這是盡頭而不是壞掉。
///
/// 往上捲到一半就到頂,多半是主機只存了這麼多,不是手機截短(#1377 實測,主機服務 0.28.0-beta.88、herdr 0.9.5;本機 buffer 10,000 行完整保留):
/// 主機靠 herdr 的畫面重畫差異補歷史,所以 (1) 沒開過終端機串流的 Pane 沒有歷史;(2) 兩次畫面更新之間捲過超過一個畫面的行補不回來;
/// (3) 寬的 Pane 受每個 Pane 的記憶體預算限制;(4) Claude Code 這類全螢幕介面以重繪取代換行,本來就很少;(5) 主機服務重啟後歸零。
/// 要改善得改主機端(purrdr.host),app 只照實顯示盡頭。
@MainActor
public protocol EarliestHistoryReporting: AnyObject {
    /// 畫面回報本機 scrollback 是否已捲到最頂。
    func setReachedEarliestHistory(_ reached: Bool)
    var reachedEarliestHistory: Bool { get }
}

/// 本機 scrollback 離最底幾列(#902):捲動視圖的內容高度、可視高度、目前位移與每列高度換算。
public enum LocalScrollOffset {
    public static func rowsAwayFromBottom(contentHeight: Double, viewportHeight: Double, offsetY: Double, cellHeight: Double) -> Int {
        guard cellHeight > 0 else { return 0 }
        let bottom = max(0, contentHeight - viewportHeight)
        return max(0, Int(((bottom - offsetY) / cellHeight).rounded()))
    }

    /// 捲到最頂了嗎(#1377):內容比可視高度高(有歷史可捲),而且位移已到頂(容許半格以內的誤差)。
    public static func isAtEarliest(contentHeight: Double, viewportHeight: Double, offsetY: Double, cellHeight: Double) -> Bool {
        guard cellHeight > 0, contentHeight - viewportHeight >= cellHeight / 2 else { return false }
        return offsetY <= cellHeight / 2
    }
}

/// Pane 終端機的捲動位置(#922,從 `TerminalChromeState` 拆出):「離開最新」是離最底的列數——
/// 主機不認得重播時沒有本機 scrollback,以送出的捲動列數累計(`scrolled`);認得時由畫面回報本機 scrollback 的位置(`setLocalOffset`,#902)。
/// 也是「alternate screen 的程式自己處理捲動」(`programHandlesScroll`)的唯一來源。導覽列顯示(`TerminalChromeState`)與「回到最新」按鈕共用它。
public struct TerminalScrollPosition: Equatable, Sendable {
    public private(set) var offsetRows = 0
    public private(set) var programHandlesScroll = false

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

    /// 本機 scrollback 的位置(#902):畫面直接回報離最底幾列,不是累計送出的列數。alternate screen 時沒有位移。
    public mutating func setLocalOffset(rows: Int) {
        guard !programHandlesScroll else { return }
        offsetRows = max(0, rows)
    }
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
    /// 程式(alternate screen)自己處理捲動:滾輪要送給程式。
    public var programHandlesScroll: Bool { position.programHandlesScroll }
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

    /// 本機 scrollback 的位置(#902):往上離開最底才隱藏導覽列(點一下恢復的狀態保留到下次往上捲)。
    public mutating func setLocalOffset(rows: Int) {
        let before = position.offsetRows
        position.setLocalOffset(rows: rows)
        if position.offsetRows > before { revealedByTap = false }
    }

    public mutating func tapped() { revealedByTap = true }

    public mutating func returnedToBottom() {
        position.returnedToLatest()
        revealedByTap = false
    }
}
