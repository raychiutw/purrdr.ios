import Foundation
import Testing

/// 不能點的狀態文字不用主色(#639、spec #634):主色代表可以點的東西,狀態文字用主色會像按鈕。
@Suite("狀態文字顏色用法")
struct StatusTextColorUsageTests {
    @Test("Plus「使用中」不用主色(.tint)")
    func plusInUseIsNotAccent() throws {
        let plus = try SourceScan.file("PlusView.swift")
        let inUse = try #require(plus.matches(#"Text("In Use")"#).first)
        let modifiers = plus.all.modifierChain(after: inUse)
        #expect(!modifiers.contains(".tint*"), "「使用中」是不能點的狀態,不要用主色")
        #expect(!modifiers.contains("*accentColor*") && !modifiers.contains("Color.accent*"))
    }
}
