import Foundation
import PurrdrCore

/// 手機上隱藏 CLI 自己畫的狀態列(#1378):Claude Code 輸入框下分隔線以下到畫面底(狀態列、bypass 提示、背景 agents 窗格),
/// 手機改由 app 自己的狀態列摘要呈現。只在手機顯示上略過最底那幾列,不改送給主機的格數與 resize。
///
/// 列數只來自主機的 `bottom_rows`(ADR-0037,app 不讀畫面文字);主機沒給、看不出、或畫面尺寸對不上就不隱藏(寧可多顯示)。
public enum TerminalBottomHiding {
    /// 要略過的最底列數。
    /// - Parameters:
    ///   - hides: 使用者的開關。
    ///   - isAwayFromLatest: 已往上捲離開最新:最底的列是歷史,不是 CLI 的狀態列,不隱藏。
    ///   - gridRows: 手機終端機目前的列數(沒量到是 `nil`)。
    public static func hiddenRows(statusBar: ReportedStatusBar?, hides: Bool, isAwayFromLatest: Bool, gridRows: Int?) -> Int {
        guard hides, !isAwayFromLatest, let statusBar, let bottomRows = statusBar.bottomRows,
            let screenRows = statusBar.screenRows, let gridRows, gridRows == screenRows
        else { return 0 }
        return min(bottomRows, max(gridRows - 1, 0))
    }
}

/// 「隱藏 CLI 狀態列」開關的本機存放處(#1378):存這支裝置、不同步,預設隱藏。
@MainActor
public protocol TerminalStatusBarPreferenceStore: AnyObject {
    var hidesCLIStatusBar: Bool { get set }
}

/// 只在記憶體:測試用。
@MainActor
public final class InMemoryTerminalStatusBarPreferenceStore: TerminalStatusBarPreferenceStore {
    public var hidesCLIStatusBar: Bool

    public init(hidesCLIStatusBar: Bool = true) {
        self.hidesCLIStatusBar = hidesCLIStatusBar
    }
}

/// 存在 `UserDefaults`(只在這支裝置,不同步);沒設過是隱藏。
@MainActor
public final class UserDefaultsTerminalStatusBarPreferenceStore: TerminalStatusBarPreferenceStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "terminalHidesCLIStatusBar") {
        self.defaults = defaults
        self.key = key
    }

    public var hidesCLIStatusBar: Bool {
        get { defaults.object(forKey: key) as? Bool ?? true }
        set { defaults.set(newValue, forKey: key) }
    }
}
