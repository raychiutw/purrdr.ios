import PurrdrAgentFeatures
import SwiftUI

extension Image {
    /// 依名稱畫符號:自訂符號走 asset catalog,其餘是系統 SF Symbol。
    init(symbolName: String) {
        if TerminalSymbol.isCustom(symbolName) {
            self.init(symbolName)
        } else {
            self.init(systemName: symbolName)
        }
    }
}
