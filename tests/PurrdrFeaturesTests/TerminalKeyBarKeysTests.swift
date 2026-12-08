import Foundation
import PurrdrCore
import Testing

/// 終端機按鍵列的鍵組成(#1119):貼上或收起軟體鍵盤後,要有 Enter 才送得出去。
/// `TerminalKeyBar` 只在 UIKit 平台編譯(macOS 的 `swift test` 看不到),所以以原始碼文字守門;
/// 實際按下後送出 Return 由 UI 測試 `PaneTerminalUITests` 守。
@Suite("終端機按鍵列的鍵")
struct TerminalKeyBarKeysTests {
    private static var source: String {
        get throws {
            let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            return try String(contentsOf: root.appending(path: "src/PurrdrFeatures/PaneTerminalView.swift"), encoding: .utf8)
        }
    }

    @Test("按鍵列有 Enter 鍵:識別碼 enter、送 TerminalKey.enter")
    func keyBarHasEnter() throws {
        let source = try Self.source
        #expect(source.contains("BarKey(id: \"enter\""), "按鍵列缺 Enter(terminal.key.enter)")
        #expect(source.contains("key: .enter"), "Enter 鍵要送 TerminalKey.enter")
    }

    @Test("TerminalKey.enter 編碼成 Return(0x0D)")
    func enterEncodesToReturn() {
        #expect(TerminalKey.enter.bytes() == Data([0x0D]))
    }
}
