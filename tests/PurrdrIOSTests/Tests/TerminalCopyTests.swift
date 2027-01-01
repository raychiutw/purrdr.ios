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

    /// 記主機讀了幾次。
    @MainActor
    final class Host {
        var reads = 0
        var text: String? = TerminalCopyTests.command
    }

    /// 讀主機由 `host` 回應,並在設好讀取之後才選取(選取當下就要送出請求)。
    static func selected(_ host: Host) -> PurrdrTerminalView {
        let view = Self.view()
        view.selection.selectNone()
        view.readHostText = {
            host.reads += 1
            return host.text
        }
        view.selection.setSelection(start: Position(col: 0, row: 0), end: Position(col: command.count - 40, row: 1))
        return view
    }

    @Test("選取跨兩列就先問主機;按「拷貝」時已有結果,當下寫進剪貼簿的就是併好的,不再問第二次")
    func prefetchesOnSelection() async {
        let host = Host()
        let view = Self.selected(host)
        defer { UIPasteboard.remove(withName: view.pasteboard.name) }
        await view.hostRead?.task?.value
        #expect(host.reads == 1)

        view.copy(nil)

        // 不等任何事:立刻貼上就要是併好的。
        #expect(view.pasteboard.string == Self.command)
        await view.copyRewrite?.value
        #expect(host.reads == 1)
    }

    @Test("按「拷貝」時主機還沒回:先寫保留換行的,回來再改寫,不送第二個請求")
    func waitsForInFlightRead() async {
        let host = Host()
        let view = Self.selected(host)
        defer { UIPasteboard.remove(withName: view.pasteboard.name) }

        // 讀取的 Task 還沒有機會執行。
        view.copy(nil)
        #expect(view.pasteboard.string == Self.command.prefix(40) + "\n" + Self.command.dropFirst(40))
        await view.copyRewrite?.value

        #expect(view.pasteboard.string == Self.command)
        #expect(host.reads == 1)
    }

    @Test("單列選取不問主機;選取改變或取消時丟掉舊結果")
    func discardsStaleRead() async {
        let host = Host()
        let view = Self.selected(host)
        defer { UIPasteboard.remove(withName: view.pasteboard.name) }
        let first = view.hostRead
        await first?.task?.value

        view.selection.setSelection(start: Position(col: 0, row: 0), end: Position(col: 5, row: 0))
        #expect(view.hostRead == nil)

        view.selection.setSelection(start: Position(col: 2, row: 0), end: Position(col: 5, row: 1))
        #expect(view.hostRead !== first)
        await view.hostRead?.task?.value
        #expect(host.reads == 2)

        view.selection.selectNone()
        #expect(view.hostRead == nil)
    }

    /// 拖曳選取中途的手勢。
    final class DraggingPan: UIPanGestureRecognizer {
        var fakeState = UIGestureRecognizer.State.changed
        override var state: UIGestureRecognizer.State {
            get { fakeState }
            set { fakeState = newValue }
        }
    }

    @Test("拖曳選取途中不送請求,放開才送一次")
    func readsAfterDragEnds() async {
        let host = Host()
        let view = Self.view()
        defer { UIPasteboard.remove(withName: view.pasteboard.name) }
        view.selection.selectNone()
        view.readHostText = {
            host.reads += 1
            return host.text
        }
        let pan = DraggingPan()
        view.addGestureRecognizer(pan)

        view.selection.setSelection(start: Position(col: 0, row: 0), end: Position(col: 3, row: 1))
        view.selection.setSelection(start: Position(col: 0, row: 0), end: Position(col: 9, row: 1))
        #expect(view.hostRead == nil)

        pan.fakeState = .ended
        view.selectionPanChanged(pan)
        await view.hostRead?.task?.value

        #expect(host.reads == 1)
    }

    /// 記「捲到游標」被叫幾次(沒有 window scene 時它本身不會動)。
    final class ScrollSpy: UITextView {
        var scrolls = 0
        override func scrollRangeToVisible(_ range: NSRange) { scrolls += 1 }
    }

    @Test("選取文字頁:第一次開啟捲到最底;主機結果回來更新文字時不動使用者的捲動位置")
    func updatingTextKeepsScrollPosition() {
        let view = ScrollSpy(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let lines = (0..<200).map { "line \($0)" }.joined(separator: "\n")
        SelectableTextBody.show(lines, in: view)
        #expect(view.scrolls == 1)
        view.layoutIfNeeded()
        view.contentOffset = CGPoint(x: 0, y: 100)

        SelectableTextBody.show(lines + "\nmore", in: view)

        #expect(view.scrolls == 1)
        #expect(view.contentOffset.y == 100)
    }
}
#endif
