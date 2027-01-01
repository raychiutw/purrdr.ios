#if os(iOS)
import Foundation
import PurrdrTestSupport
import SwiftTerm
import Testing
import UIKit
@testable import PurrdrFeatures

/// 終端機選取後按「拷貝」(#1745):真的 `PurrdrTerminalView`;規則本身在 `swift test` 驗。
/// 每條用自己的剪貼簿,不碰系統剪貼簿(讀系統剪貼簿會跳「想要貼上」詢問,測試會一直等)。
@Suite(.serialized)
@MainActor
struct TerminalCopyTests {
    static let command = "claude --resume 0123abcd-4567-89ef-0123-456789abcdef"

    /// 40×24 的終端機,餵主機逐列定位重畫的指令(第 1、2 列),選起這兩列。
    static func view() -> PurrdrTerminalView {
        let view = PurrdrTerminalView(frame: .zero, font: .monospacedSystemFont(ofSize: 13, weight: .regular))
        let terminal = view.getTerminal()
        terminal.resize(cols: 40, rows: 24)
        terminal.feed(text: "\u{1B}[1;1H" + command.prefix(40) + "\u{1B}[2;1H" + command.dropFirst(40))
        view.selection.setSelection(start: Position(col: 0, row: 0), end: Position(col: command.count - 40, row: 1))
        view.pasteboard = .withUniqueName()
        return view
    }

    @Test("拷貝自動折行的指令:主機依據回來後剪貼簿是一行")
    func copiesWrappedCommandAsOneLine() async {
        let view = Self.view()
        defer { UIPasteboard.remove(withName: view.pasteboard.name) }
        view.readHostText = { Self.command }

        view.copy(nil)
        await view.copyRewrite?.value

        #expect(view.pasteboard.string == Self.command)
    }

    @Test("沒有主機依據:拷貝的內容保留換行")
    func copiesRowsWithoutHost() async {
        let view = Self.view()
        defer { UIPasteboard.remove(withName: view.pasteboard.name) }

        view.copy(nil)

        #expect(view.pasteboard.string == Self.command.prefix(40) + "\n" + Self.command.dropFirst(40))
    }

    @Test("主機沒回(讀取失敗或逾時):保留已寫入的內容")
    func keepsWrittenTextWhenHostFails() async {
        let view = Self.view()
        defer { UIPasteboard.remove(withName: view.pasteboard.name) }
        view.readHostText = { nil }

        view.copy(nil)
        await view.copyRewrite?.value

        #expect(view.pasteboard.string == Self.command.prefix(40) + "\n" + Self.command.dropFirst(40))
        #expect(!view.selectionActive)
    }

    @Test("等主機時使用者又拷貝了別的:不蓋掉")
    func doesNotOverwriteNewerPasteboard() async {
        let view = Self.view()
        let pasteboard = view.pasteboard
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        view.readHostText = {
            pasteboard.string = "other"
            return Self.command
        }

        view.copy(nil)
        await view.copyRewrite?.value

        #expect(view.pasteboard.string == "other")
    }
}
#endif
