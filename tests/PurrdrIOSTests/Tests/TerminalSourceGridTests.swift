#if os(iOS)
import PurrdrAgentFeatures
import PurrdrCore
@testable import SwiftTerm
import Testing
import UIKit
@testable import PurrdrFeatures

/// 來源持有尺寸的終端機版面(#1607):欄列數照來源、比手機寬時可捲動、游標看得到。
@Suite(.serialized)
@MainActor
struct TerminalSourceGridTests {
    private func makeScreen() -> (UIWindow, TerminalScreenContainer) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        let screen = TerminalScreenContainer(
            terminalView: PurrdrTerminalView(frame: .zero, font: TerminalTypography.font(size: 13)))
        screen.pinsAgainstKeyboard = true
        screen.frame = window.bounds
        window.addSubview(screen)
        window.isHidden = false
        screen.layoutIfNeeded()
        return (window, screen)
    }

    @Test("視圖排成來源的欄列數,比手機寬時外層可左右捲動")
    func gridFollowsSource() throws {
        let (_, screen) = makeScreen()

        screen.sourceGrid = TerminalGrid(columns: 160, rows: 50)

        #expect(screen.terminalView.getTerminal().cols == 160)
        #expect(screen.terminalView.getTerminal().rows == 50)
        let panner = try #require(screen.panner)
        #expect(panner.contentSize.width > panner.bounds.width)
    }

    @Test("游標移到畫面外時捲到看得到;游標沒動就不把使用者移開的畫面拉回去")
    func cursorStaysVisible() throws {
        let (_, screen) = makeScreen()
        screen.sourceGrid = TerminalGrid(columns: 160, rows: 50)
        let panner = try #require(screen.panner)

        screen.terminalView.feed(text: "\u{1B}[50;150Hx")
        screen.terminalDisplayDidUpdate()

        #expect(panner.contentOffset.x > 0)
        #expect(panner.contentOffset.y > 0)

        panner.contentOffset = .zero
        screen.terminalDisplayDidUpdate()

        #expect(panner.contentOffset == .zero)
    }

    @Test("使用者自己平移後暫停跟隨,打字或貼上後恢復")
    func panningPausesFollowing() throws {
        let (_, screen) = makeScreen()
        screen.sourceGrid = TerminalGrid(columns: 160, rows: 50)
        let panner = try #require(screen.panner)

        screen.scrollViewWillBeginDragging(panner)
        screen.terminalView.feed(text: "\u{1B}[50;150Hx")
        screen.terminalDisplayDidUpdate()

        #expect(panner.contentOffset == .zero)

        screen.userTyped()
        screen.layoutIfNeeded()

        #expect(panner.contentOffset.x > 0)
    }

    @Test("手機持有尺寸:沒有外層捲動,視圖寬度跟著容器")
    func deviceOwnedUnchanged() {
        let (_, screen) = makeScreen()

        #expect(screen.panner == nil)
        #expect(screen.terminalView.frame.width == 390)
    }
}
#endif
