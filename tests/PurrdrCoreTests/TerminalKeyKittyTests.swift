import Foundation
import PurrdrCore
import Testing

/// Kitty 鍵盤協定的按鍵編碼(#907;登入 Shell 才有,主機回報 `kitty_keyboard_flags`)。
@Suite("TerminalKey 的 Kitty 鍵盤協定編碼")
struct TerminalKeyKittyTests {
    private static func bytes(_ key: TerminalKey, _ modifiers: TerminalModifiers = [], flags: Int = 1) -> [UInt8] {
        Array(key.bytes(modifiers: modifiers, applicationCursor: false, kittyFlags: flags))
    }

    @Test("沒有 Kitty 旗標:Enter 送 CR、Backspace 送 DEL,Alt 前置 ESC,與舊編碼一致")
    func legacyEnterAndBackspace() {
        #expect(Self.bytes(.enter, flags: 0) == [0x0D])
        #expect(Self.bytes(.enter, .shift, flags: 0) == [0x0D])
        #expect(Self.bytes(.enter, .alt, flags: 0) == [0x1B, 0x0D])
        #expect(Self.bytes(.backspace, flags: 0) == [0x7F])
        #expect(Self.bytes(.backspace, .alt, flags: 0) == [0x1B, 0x7F])
    }

    @Test("沒有 Kitty 旗標:既有按鍵編碼不變(含只開其他旗標位元)")
    func legacyUnchanged() {
        #expect(Self.bytes(.escape, flags: 0) == [0x1B])
        #expect(Self.bytes(.tab, .shift, flags: 0) == Array("\u{1B}[Z".utf8))
        #expect(Self.bytes(.character("a"), .control, flags: 0) == [0x01])
        #expect(Self.bytes(.character("a"), .control, flags: 2) == [0x01])
    }

    @Test("Kitty 消歧模式:Shift+Enter 送 CSI 13;2 u,Ctrl+Enter 送 CSI 13;5 u,沒修飾的 Enter 仍是 CR")
    func modifiedEnter() {
        #expect(Self.bytes(.enter, .shift) == Array("\u{1B}[13;2u".utf8))
        #expect(Self.bytes(.enter, .control) == Array("\u{1B}[13;5u".utf8))
        #expect(Self.bytes(.enter, [.shift, .alt]) == Array("\u{1B}[13;4u".utf8))
        #expect(Self.bytes(.enter) == [0x0D])
    }

    @Test("Kitty 消歧模式:Esc 送 CSI 27 u;Tab、Backspace 帶修飾才用 CSI u")
    func escapeTabBackspace() {
        #expect(Self.bytes(.escape) == Array("\u{1B}[27u".utf8))
        #expect(Self.bytes(.escape, .alt) == Array("\u{1B}[27;3u".utf8))
        #expect(Self.bytes(.tab) == [0x09])
        #expect(Self.bytes(.tab, .shift) == Array("\u{1B}[9;2u".utf8))
        #expect(Self.bytes(.backspace) == [0x7F])
        #expect(Self.bytes(.backspace, .control) == Array("\u{1B}[127;5u".utf8))
    }

    @Test("Kitty 消歧模式:字元加 Ctrl 或 Alt 送 CSI <字元碼>;<修飾> u(字母用小寫碼),只有 Shift 照舊送字")
    func modifiedCharacters() {
        #expect(Self.bytes(.character("a"), .control) == Array("\u{1B}[97;5u".utf8))
        #expect(Self.bytes(.character("A"), .alt) == Array("\u{1B}[97;3u".utf8))
        #expect(Self.bytes(.character("i"), .control) == Array("\u{1B}[105;5u".utf8))
        #expect(Self.bytes(.character("a")) == [0x61])
        #expect(Self.bytes(.character("A"), .shift) == [0x41])
    }

    @Test("Kitty 旗標 8(全部按鍵送跳脫碼):沒修飾的 Enter、Tab、Backspace、字元也用 CSI u")
    func allKeysAsEscapeCodes() {
        #expect(Self.bytes(.enter, flags: 8) == Array("\u{1B}[13u".utf8))
        #expect(Self.bytes(.tab, flags: 8) == Array("\u{1B}[9u".utf8))
        #expect(Self.bytes(.backspace, flags: 8) == Array("\u{1B}[127u".utf8))
        #expect(Self.bytes(.character("a"), flags: 8) == Array("\u{1B}[97u".utf8))
    }

    @Test("Kitty 模式下方向鍵、Page、功能鍵編碼不變,仍依 DECCKM")
    func cursorKeysUnchanged() {
        #expect(Self.bytes(.up) == Array("\u{1B}[A".utf8))
        #expect(Array(TerminalKey.up.bytes(modifiers: [], applicationCursor: true, kittyFlags: 1)) == Array("\u{1B}OA".utf8))
        #expect(Self.bytes(.up, .control) == Array("\u{1B}[1;5A".utf8))
        #expect(Self.bytes(.pageUp) == Array("\u{1B}[5~".utf8))
        #expect(Self.bytes(.function(.f5), .shift) == Array("\u{1B}[15;2~".utf8))
    }

    @Test("TerminalModifiers.release 帶 Kitty 旗標並放開黏著修飾鍵")
    func releaseCarriesKittyFlags() {
        var modifiers: TerminalModifiers = [.control]
        let sent = modifiers.release(encoding: .enter, adding: [.shift], applicationCursor: false, kittyFlags: 1)
        #expect(Array(sent) == Array("\u{1B}[13;6u".utf8))
        #expect(modifiers.isEmpty)
    }
}
