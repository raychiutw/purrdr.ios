import Foundation
import PurrdrCore
import SwiftUI

/// 終端機配色的選擇(#1506):存在這支手機的 `UserDefaults`、不同步,與 `AppearancePreference` 同一種存法。
/// 終端機畫面以 `@AppStorage` 讀同一個 key,所以選了立即套用到開著的 Pane 終端機與登入 Shell。
public enum TerminalColorPreference {
    /// `@AppStorage` key。
    public static let storageKey = "terminalColorScheme"

    /// 認不得或沒存過就是預設(現在的配色)。
    public static func stored(in defaults: UserDefaults) -> TerminalColorScheme {
        TerminalColorScheme.scheme(for: defaults.string(forKey: storageKey))
    }

    public static func store(_ scheme: TerminalColorScheme, in defaults: UserDefaults) {
        defaults.set(scheme.id, forKey: storageKey)
    }
}

extension TerminalColorScheme {
    /// 終端機頁(內容、導覽列、等待橫幅)的深淺:跟配色走,不跟 App 外觀。
    var appearance: ColorScheme { isLight ? .light : .dark }
}
