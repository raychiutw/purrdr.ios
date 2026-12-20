#if os(iOS)
import PurrdrCore
@testable import SwiftTerm
import Testing
import UIKit
@testable import PurrdrFeatures

/// 換終端機配色真的改到 SwiftTerm 的色表、背景與前景(#1506):建 `PurrdrTerminalView`、餵帶色字元,`apply` 換配色後逐項比對。
@Suite(.serialized)
@MainActor
struct TerminalColorApplyTests {
    private func makeView() -> PurrdrTerminalView {
        let view = PurrdrTerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), font: TerminalTypography.font(size: 13))
        TerminalScreen.apply(TerminalColorScheme.standard, to: view)
        // 紅字(ANSI 31)、亮綠字(92)、一般前景。
        view.feed(text: "\u{1B}[31mred\u{1B}[0m \u{1B}[92mgreen\u{1B}[0m plain")
        return view
    }

    private func rgb(_ color: UIColor) -> [Int] {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map { Int(($0 * 255).rounded()) }
    }

    @Test("apply 換配色:色表、背景、前景、游標格顏色都跟著換,記下目前配色")
    func applyChangesPaletteBackgroundAndForeground() {
        let view = makeView()
        let dracula = TerminalColorScheme.scheme(for: "dracula")
        let before = view.cursorCellColors  // 預設:黑底
        #expect(rgb(before.background) == [0, 0, 0])
        #expect(view.appliedColorSchemeID == TerminalColorScheme.defaultID)

        TerminalScreen.apply(dracula, to: view)

        #expect(view.appliedColorSchemeID == "dracula")
        #expect(rgb(view.nativeBackgroundColor) == [dracula.background.red, dracula.background.green, dracula.background.blue].map(Int.init))
        #expect(rgb(view.nativeForegroundColor) == [dracula.foreground.red, dracula.foreground.green, dracula.foreground.blue].map(Int.init))
        #expect(view.installedPalette.count == 16)
        for (index, color) in dracula.ansi.enumerated() {
            let installed = view.installedPalette[index]
            #expect(installed.red == UInt16(color.red) * 257 && installed.green == UInt16(color.green) * 257 && installed.blue == UInt16(color.blue) * 257, "第 \(index) 號")
        }
        // SwiftTerm 內部的色表也換了(不只是我們記的那份):模擬器回報的第 1 號顏色是 Dracula 的紅。
        let terminalRed = view.getTerminal().ansiColors[1]
        #expect(terminalRed.red == UInt16(dracula.ansi[1].red) * 257)
        // 實際畫面用的對應(紅字 ANSI 1、亮綠字 ANSI 10)也是新色。
        #expect(rgb(view.mapColor(color: .ansi256(code: 1), isFg: true, isBold: false))
            == [dracula.ansi[1].red, dracula.ansi[1].green, dracula.ansi[1].blue].map(Int.init))
        #expect(rgb(view.mapColor(color: .ansi256(code: 10), isFg: true, isBold: false))
            == [dracula.ansi[10].red, dracula.ansi[10].green, dracula.ansi[10].blue].map(Int.init))
        #expect(view.cursorCellColors.background != before.background)
    }
}
#endif
