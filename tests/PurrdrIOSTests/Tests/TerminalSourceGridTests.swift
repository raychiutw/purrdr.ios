#if os(iOS)
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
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

    @Test("換回手機持有尺寸:拿掉外層捲動,視圖與格數回到容器大小")
    func backToDevice() {
        let (_, screen) = makeScreen()
        let device = (screen.terminalView.getTerminal().cols, screen.terminalView.getTerminal().rows)
        screen.sourceGrid = TerminalGrid(columns: 160, rows: 50)

        screen.sourceGrid = nil

        #expect(screen.panner == nil)
        #expect(screen.terminalView.superview === screen)
        #expect(screen.terminalView.frame.width == 390)
        #expect(screen.terminalView.getTerminal().cols == device.0)
        #expect(screen.terminalView.getTerminal().rows == device.1)
    }

    @Test("照來源的欄列數排時,回報手機放得下幾格(不是來源的格數)")
    func reportsDeviceGrid() async throws {
        let (_, screen) = makeScreen()
        let device = TerminalGrid(columns: screen.terminalView.getTerminal().cols, rows: screen.terminalView.getTerminal().rows)
        var reported: [TerminalGrid] = []
        screen.onDeviceGrid = { reported.append($0) }

        screen.sourceGrid = TerminalGrid(columns: 160, rows: 50)
        try await waitUntil { !reported.isEmpty }

        #expect(reported == [device])
    }

    @Test("放得下的格數在排版之後才回報,同一輪的變化併成最後一次")
    func reportsAfterLayout() async throws {
        let (_, screen) = makeScreen()
        var reported: [TerminalGrid] = []
        screen.onDeviceGrid = { reported.append($0) }

        screen.sourceGrid = TerminalGrid(columns: 160, rows: 50)
        screen.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        screen.layoutIfNeeded()

        #expect(reported.isEmpty)
        try await waitUntil { !reported.isEmpty }
        // 不照來源排了,模擬器的格數就是這個大小放得下的格數。
        screen.onDeviceGrid = nil
        screen.sourceGrid = nil
        screen.layoutIfNeeded()
        let fitting = TerminalGrid(columns: screen.terminalView.getTerminal().cols, rows: screen.terminalView.getTerminal().rows)
        #expect(reported == [fitting])
    }

    @Test("照來源的欄列數排時,模擬器回報的格數不交給 model", arguments: [true, false])
    func simulatorSizeIgnored(showsSourceGrid: Bool) {
        let (_, screen) = makeScreen()
        let model = PaneTerminalModel(
            client: PaneTerminalClient(connection: FakeHostConnection()), paneID: "w1:p1", title: "t")
        let coordinator = TerminalScreen.Coordinator(model: model, clipboardRequests: ClipboardWriteRequests())
        screen.terminalView.showsSourceGrid = showsSourceGrid

        coordinator.sizeChanged(source: screen.terminalView, newCols: 132, newRows: 30)

        #expect((model.status == .waitingForSize) == showsSourceGrid)
    }

    @Test("來源的終端機關掉滑鼠回報後,程式開滑鼠模式不裝拖曳手勢", arguments: [true, false])
    func mouseReporting(allowed: Bool) {
        let (_, screen) = makeScreen()
        screen.terminalView.allowMouseReporting = allowed
        let before = screen.terminalView.gestureRecognizers?.count ?? 0

        screen.terminalView.feed(text: "\u{1B}[?1002h")

        #expect(((screen.terminalView.gestureRecognizers?.count ?? 0) > before) == allowed)
    }
}
#endif
