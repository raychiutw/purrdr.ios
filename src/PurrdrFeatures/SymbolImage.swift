import SwiftUI

extension Image {
    /// 依名稱畫系統 SF Symbol(終端機圖示也是系統符號,#919)。
    init(symbolName: String) {
        self.init(systemName: symbolName)
    }
}
