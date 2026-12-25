#if os(iOS)
import Foundation
import PurrdrCore
import PurrdrTestSupport
import SwiftTerm
import Testing
import UIKit
@testable import PurrdrFeatures

/// 按鍵列常駐後的遮擋行為(#991):Pane 終端機的按鍵列蓋在底部,鍵盤收起時游標在最底列也要上移到按鍵列之上,
/// 且終端機視圖高度(格數)不變。以真正的終端機畫面放進視窗驗證(沒有 keyboardWillShow,等於鍵盤收起)。
@Suite(.serialized)
@MainActor
struct TerminalKeyBarObscuredIOSTests {
    private let windowHeight: CGFloat = 600

    private func mount(obscuredBottom: Double) async throws -> (UIWindow, TerminalScreenContainer) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: windowHeight))
        let screen = TerminalScreenContainer(
            terminalView: PurrdrTerminalView(frame: .zero, font: UIFont.monospacedSystemFont(ofSize: 13, weight: .regular))
        )
        screen.pinsAgainstKeyboard = true
        screen.obscuredBottom = obscuredBottom
        let controller = UIViewController()
        controller.view = screen
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        // 把游標移到最底一列(不捲出 scrollback:Pane 終端機沒有本機 scrollback,游標座標就在視窗內)。
        screen.terminalView.feed(text: "\u{1B}[999;1H$ ")
        // SwiftTerm 節流後才更新游標位置:等游標到下半部。
        #expect(await pollUntil(limit: ChatListStage.limit) { screen.terminalView.caretFrame.minY > windowHeight / 2 })
        screen.terminalDisplayDidUpdate()
        screen.layoutIfNeeded()
        return (window, screen)
    }

    @Test("鍵盤收起、按鍵列蓋在底部、游標在最底列:視圖上移到游標在按鍵列之上,高度不變")
    func caretOnLastRowShiftsAboveOverlayKeyBarWithKeyboardCollapsed() async throws {
        let keyBarHeight = 56.0
        let (window, screen) = try await mount(obscuredBottom: keyBarHeight)
        defer { window.isHidden = true }
        let frame = screen.terminalView.frame
        #expect(frame.height == windowHeight, "格數不能變:視圖高度要等於容器高度")
        #expect(frame.minY < 0, "游標在最底列時要上移")
        let caretBottomInContainer = screen.terminalView.caretFrame.maxY + frame.minY
        #expect(caretBottomInContainer <= windowHeight - keyBarHeight + 0.5, "游標列被按鍵列擋住:\(caretBottomInContainer)")
    }

    @Test("沒有遮擋(登入 Shell 的按鍵列在版面裡)時不上移")
    func noShiftWithoutObscuredBottom() async throws {
        let (window, screen) = try await mount(obscuredBottom: 0)
        defer { window.isHidden = true }
        #expect(screen.terminalView.frame.minY == 0)
        #expect(screen.terminalView.frame.height == windowHeight)
    }
}
#endif
