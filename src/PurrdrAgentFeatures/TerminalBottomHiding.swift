import Foundation
import PurrdrCore

/// 手機上隱藏 CLI 自己畫的狀態列(#1378):Claude Code 輸入框下分隔線以下到畫面底(狀態列、bypass 提示、背景 agents 窗格),
/// 手機改由 app 自己的狀態列摘要呈現。只在手機顯示上略過最底那幾列,不改送給主機的格數與 resize。
///
/// 列數只來自主機的 `bottom_rows`(ADR-0037,app 不讀畫面文字);主機沒給、看不出、或畫面尺寸對不上就不隱藏(寧可多顯示)。
public enum TerminalBottomHiding {
    /// 終端機的格數(欄與列)。
    public struct Grid: Equatable, Sendable {
        public var columns: Int
        public var rows: Int

        public init(columns: Int, rows: Int) {
            self.columns = columns
            self.rows = rows
        }
    }

    /// 要略過的最底列數。三個列數必須一致才隱藏,否則 0:
    /// - `measured`:畫面量到的目前格數(`viewDidResize`),捏合字級、旋轉時馬上變;
    /// - `sent`:已送給主機的格數(resize 去抖 250 ms 後才更新,主機畫面是這個尺寸);
    /// - 主機判讀的 `screen_rows` 要等於 `sent.rows`。
    /// resize 還在途中(`measured != sent`)時畫面與主機判讀的不是同一份,不隱藏。
    ///
    /// 不看捲動位置:略過的列數固定,捲到哪都一樣(歷史每一列在其他捲動位置都看得到,只有在最新時最底那幾列才是 CLI 的狀態列),
    /// 所以畫面不會因為捲動而跳動。
    public static func hiddenRows(statusBar: ReportedStatusBar?, hides: Bool, measured: Grid?, sent: Grid?) -> Int {
        guard hides, let statusBar, let bottomRows = statusBar.bottomRows, let screenRows = statusBar.screenRows,
            let measured, let sent, measured == sent, sent.rows == screenRows
        else { return 0 }
        return min(bottomRows, max(sent.rows - 1, 0))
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
