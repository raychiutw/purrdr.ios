import Foundation
import Testing
@testable import PurrdrCore

/// 終端機配色的純值規則(#1506):每套 16 色加背景前景、前景對背景的對比、預設等於舊配色、認不得的識別退回預設。
@Suite("終端機配色")
struct TerminalColorSchemeTests {
    static let ids = TerminalColorScheme.all.map(\.id)

    @Test("至少有預設與四套內建配色,識別不重複")
    func catalog() {
        #expect(Self.ids.first == TerminalColorScheme.defaultID)
        #expect(Self.ids.count >= 5)
        #expect(Set(Self.ids).count == Self.ids.count)
    }

    @Test("每套都有 16 色", arguments: TerminalColorScheme.all)
    func sixteenColors(scheme: TerminalColorScheme) {
        #expect(scheme.ansi.count == 16)
        #expect(!scheme.name.isEmpty)
    }

    @Test("前景對背景對比 ≥ 4.5:1", arguments: TerminalColorScheme.all)
    func foregroundContrast(scheme: TerminalColorScheme) {
        #expect(scheme.foreground.contrastRatio(with: scheme.background) >= 4.5)
    }

    /// 紅、綠、黃、藍、洋紅、青(一般 1–6、亮色 9–14)對背景至少 2.9:1。預設配色是舊配色、原樣保留(它的藍對黑底只有約 1.4)所以不在範圍;
    /// Solarized 是原作者定義的值(淺色版的綠與黃約 2.97),不調色。
    @Test("非預設配色的六種彩色對背景有基本對比", arguments: TerminalColorScheme.all.filter { $0.id != TerminalColorScheme.defaultID })
    func colorContrast(scheme: TerminalColorScheme) {
        guard scheme.ansi.count == 16 else { Issue.record("不是 16 色"); return }
        for index in Array(1...6) + Array(9...14) where index < 9 || scheme.id.hasPrefix("solarized") == false {
            #expect(scheme.ansi[index].contrastRatio(with: scheme.background) >= 2.9, "\(scheme.id) 第 \(index) 號")
        }
    }

    @Test("預設配色就是舊配色(黑底、淺灰字)")
    func defaultIsPreviousLook() {
        let standard = TerminalColorScheme.standard
        #expect(standard.id == TerminalColorScheme.defaultID)
        #expect(standard.background == ThemeColor(red: 0, green: 0, blue: 0))
        #expect(standard.foreground == ThemeColor(red: 235, green: 235, blue: 235))
        #expect(standard.ansi[1] == ThemeColor(red: 153, green: 0, blue: 1))
        #expect(standard.ansi[15] == ThemeColor(red: 229, green: 229, blue: 229))
    }

    @Test("認不得或沒有的識別退回預設,認得的回自己")
    func lookup() {
        #expect(TerminalColorScheme.scheme(for: nil).id == TerminalColorScheme.defaultID)
        #expect(TerminalColorScheme.scheme(for: "no-such").id == TerminalColorScheme.defaultID)
        for id in Self.ids { #expect(TerminalColorScheme.scheme(for: id).id == id) }
    }

    @Test("淺色與深色背景有判斷(畫面外框依它換外觀)")
    func lightness() {
        #expect(TerminalColorScheme.standard.isLight == false)
        #expect(TerminalColorScheme.scheme(for: "solarized-light").isLight)
        #expect(TerminalColorScheme.scheme(for: "dracula").isLight == false)
    }
}
