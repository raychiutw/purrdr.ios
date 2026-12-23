import PurrdrCore
@testable import PurrdrDesign

/// 測試比較品牌色用:表格的 `RGB` 轉成舊介面的 `ThemeColor`。
extension ThemeColor {
    init(_ color: RGB) {
        self.init(red: color.red, green: color.green, blue: color.blue)
    }
}
