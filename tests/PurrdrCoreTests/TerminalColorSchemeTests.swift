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

    /// 紅、綠、黃、藍、洋紅、青對背景的最低對比:一般色(1–6)全部配色(預設除外)都要 ≥ 2.9:1;預設配色是舊配色、原樣保留
    /// (它的藍對黑底只有約 1.4),不在範圍。Solarized 是原作者定義的值(淺色版的綠與黃約 2.97),不調色。
    /// 亮色(9–14)同樣 ≥ 2.9:1,**例外**:Solarized 的 9–14 是作者拿來放 base 色階的(10、11、12、14 是灰階、13 是 violet),
    /// 低對比是設計本身,所以兩套 Solarized 不檢查亮色。
    static let brightColorExemptions: Set<String> = ["solarized-dark", "solarized-light"]

    @Test("非預設配色的六種彩色對背景有基本對比", arguments: TerminalColorScheme.all.filter { $0.id != TerminalColorScheme.defaultID })
    func colorContrast(scheme: TerminalColorScheme) {
        guard scheme.ansi.count == 16 else { Issue.record("不是 16 色"); return }
        let bright = Self.brightColorExemptions.contains(scheme.id) ? [] : Array(9...14)
        for index in Array(1...6) + bright {
            #expect(scheme.ansi[index].contrastRatio(with: scheme.background) >= 2.9, "\(scheme.id) 第 \(index) 號")
        }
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
