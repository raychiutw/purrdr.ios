import Foundation
import PurrdrCore
import SwiftTerm
import Testing

/// 預設配色與舊程式(SwiftTerm 的 `defaultInstalledColors`)逐項相同(#1506);放在這裡是因為只有 Features 測試帶 SwiftTerm。
@Suite("終端機預設配色")
struct TerminalColorSchemeDefaultTests {
    @Test("預設配色就是舊配色:16 色、背景、前景逐項等於 SwiftTerm 的 defaultInstalledColors 與黑底淺灰字")
    func defaultIsPreviousLook() {
        let standard = TerminalColorScheme.standard
        #expect(standard.id == TerminalColorScheme.defaultID)
        #expect(standard.ansi.count == SwiftTerm.Color.defaultInstalledColors.count)
        for (index, expected) in SwiftTerm.Color.defaultInstalledColors.enumerated() {
            let actual = standard.ansi[index]
            #expect(UInt16(actual.red) * 257 == expected.red && UInt16(actual.green) * 257 == expected.green
                && UInt16(actual.blue) * 257 == expected.blue, "第 \(index) 號")
        }
        #expect(standard.background == ThemeColor(red: 0, green: 0, blue: 0))
        #expect(standard.foreground == ThemeColor(red: 235, green: 235, blue: 235))  // 舊程式的 UIColor(white: 0.92) = 234.6
    }
}
