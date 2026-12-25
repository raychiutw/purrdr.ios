#if os(iOS)
import CoreText
import Foundation
import PurrdrCore
import PurrdrTestSupport
import SwiftTerm
import Testing
import UIKit
@testable import PurrdrFeatures

/// 組字浮層與選字窗定位(#140):以真正的終端機畫面與輸入元件放進視窗驗證。
@Suite(.serialized)
@MainActor
struct TerminalCompositionOverlayTests {
    private func mount() async throws -> (UIWindow, TerminalScreenContainer) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        let screen = TerminalScreenContainer(
            terminalView: PurrdrTerminalView(frame: .zero, font: UIFont.monospacedSystemFont(ofSize: 13, weight: .regular))
        )
        let controller = UIViewController()
        controller.view = screen
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        #expect(screen.textInput.becomeFirstResponder())
        return (window, screen)
    }

    /// 餵輸出並等 SwiftTerm 更新畫面(正式畫面由 rangeChanged 呼叫 `terminalDisplayDidUpdate`)。
    private func feed(_ text: String, to screen: TerminalScreenContainer) async throws {
        let before = screen.terminalView.caretFrame
        let cursor = screen.terminalView.getTerminal().getCursorLocation()
        screen.terminalView.feed(text: text)
        let moved = screen.terminalView.getTerminal().getCursorLocation() != cursor
        // SwiftTerm 節流後才更新畫面:游標有移動就等游標框跟上;沒移動(只改底色)等排到主佇列的更新跑完。
        if moved {
            #expect(await pollUntil(limit: ChatListStage.limit) { screen.terminalView.caretFrame != before })
        } else {
            await Settling.wait(window: screen.window!) { ["\(screen.terminalView.caretFrame)"] }
        }
        screen.terminalDisplayDidUpdate()
    }

    @Test("組字時浮層出現在游標格子，寬度是組字文字的格數，accessibility 值是組字文字")
    func overlayAppearsOnCursorCellWhileComposing() async throws {
        let (window, screen) = try await mount()
        defer { window.isHidden = true }
        try await feed("$ ", to: screen)
        let cell = screen.textInput.frame
        let overlay = screen.compositionOverlay

        #expect(overlay.isHidden)
        screen.textInput.setMarkedText("ㄋㄧˇ", selectedRange: NSRange(location: 3, length: 0))

        #expect(!overlay.isHidden)
        #expect(overlay.frame.origin == cell.origin)
        #expect(overlay.frame.height == cell.height)
        // ㄋ、ㄧ 各兩格，ˇ 一格。
        #expect(abs(overlay.frame.width - cell.width * 5) < 0.01)
        #expect(overlay.accessibilityIdentifier == "terminal.composition")
        #expect(overlay.accessibilityValue == "ㄋㄧˇ")
    }

    @Test("確認或取消後浮層消失")
    func overlayHidesAfterCommitOrCancel() async throws {
        let (window, screen) = try await mount()
        defer { window.isHidden = true }
        let overlay = screen.compositionOverlay

        screen.textInput.setMarkedText("ㄋㄧˇ", selectedRange: NSRange(location: 3, length: 0))
        screen.textInput.insertText("你")
        #expect(overlay.isHidden)

        screen.textInput.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        _ = screen.textInput.resignFirstResponder()
        #expect(overlay.isHidden)

        _ = screen.textInput.becomeFirstResponder()
        screen.textInput.setMarkedText("ㄏ", selectedRange: NSRange(location: 1, length: 0))
        screen.textInput.deleteBackward()
        #expect(overlay.isHidden)
    }

    @Test("遠端游標移動時浮層跟著移動")
    func overlayFollowsRemoteCursor() async throws {
        let (window, screen) = try await mount()
        defer { window.isHidden = true }
        try await feed("$ ", to: screen)
        screen.textInput.setMarkedText("ㄋㄧ", selectedRange: NSRange(location: 2, length: 0))
        let before = screen.compositionOverlay.frame

        try await feed("\r\noutput\r\n$ ", to: screen)

        let after = screen.compositionOverlay.frame
        #expect(after.minY > before.minY)
        #expect(after.origin == screen.textInput.frame.origin)
        #expect(!screen.compositionOverlay.isHidden)
    }

    @Test("游標在寬字元後面時，格子寬度仍是一格")
    func cellWidthStaysSingleAfterWideCharacter() async throws {
        let (window, screen) = try await mount()
        defer { window.isHidden = true }
        try await feed("a", to: screen)
        let single = screen.textInput.frame

        try await feed("你", to: screen)

        #expect(abs(screen.textInput.frame.width - single.width) < 0.01)
        #expect(abs(screen.textInput.frame.minX - (single.minX + single.width * 2)) < 0.01)
    }

    @Test("firstRect／caretRect:沒有組字時是游標格子，組字中對齊組字段")
    func candidateWindowRectsFollowCursorCell() async throws {
        let (window, screen) = try await mount()
        defer { window.isHidden = true }
        try await feed("$ ", to: screen)
        let input = screen.textInput
        let cell = CGRect(origin: .zero, size: input.frame.size)

        #expect(input.firstRect(for: input.textRange(from: input.beginningOfDocument, to: input.endOfDocument)!) == cell)
        #expect(input.caretRect(for: input.endOfDocument) == CGRect(x: 0, y: 0, width: 2, height: cell.height))

        input.setMarkedText("ㄋㄧ", selectedRange: NSRange(location: 2, length: 0))
        let marked = try #require(input.markedTextRange)
        let firstRect = input.firstRect(for: marked)
        #expect(firstRect.origin == .zero)
        #expect(abs(firstRect.width - cell.width * 4) < 0.01)
        let caret = input.caretRect(for: input.endOfDocument)
        #expect(abs(caret.minX - cell.width * 4) < 0.01)
        #expect(caret.height == cell.height)
    }

    @Test("浮層背景取游標格子的顏色")
    func overlayUsesCursorCellBackground() async throws {
        let (window, screen) = try await mount()
        defer { window.isHidden = true }
        // 背景設成 256 色的 196(純紅)並清到行尾，游標格子就是紅底。
        try await feed("\u{1B}[48;5;196m\u{1B}[K", to: screen)

        screen.textInput.setMarkedText("ㄋ", selectedRange: NSRange(location: 1, length: 0))

        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        try #require(screen.compositionOverlay.backgroundColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #expect(red == 1 && green == 0 && blue == 0)
    }
    // MARK: - 基線(#879)

    /// 組字浮層的字與 SwiftTerm 已送出的字同一條基線:SwiftTerm 把基線放在格子底往上 `ceil(descent + leading)`,
    /// 以 CoreText 在那條基線畫同一個字當參考,比較兩者字跡的上下緣(8、16、28pt;英文、中文、注音)。
    @Test("組字浮層中英文字的基線與游標列已送出的字相同", arguments: [8.0, 16.0, 28.0])
    func overlayGlyphsSitOnTerminalBaseline(size: Double) throws {
        let font = TerminalTypography.font(size: size)
        let cellHeight = TerminalTypography.cellHeight(for: font)
        let cellWidth = ("W" as NSString).size(withAttributes: [.font: font]).width
        for glyph in ["a", "g", "中", "你", "ㄋ"] {
            let columns = CGFloat(TerminalCompositionLayout.columns(of: glyph))
            let box = CGSize(width: cellWidth * columns, height: cellHeight)
            let overlay = TerminalCompositionOverlay(frame: .zero)
            overlay.show(
                glyph, selectedRange: NSRange(location: 0, length: 0), frame: CGRect(origin: .zero, size: box),
                font: font, cellWidth: cellWidth, textColor: .white, backgroundColor: .black
            )
            // 浮層底部的組字底線會被量到,只量底線以上。
            let drawn = try #require(Self.inkRows(size: box) { context in
                overlay.layer.render(in: context)
                context.setFillColor(UIColor.black.cgColor)
                context.fill(CGRect(x: 0, y: cellHeight - 2, width: box.width, height: 2))
            }, "浮層沒有畫出 \(glyph)")
            let reference = try #require(Self.inkRows(size: box) { context in
                let baseline = cellHeight - ceil(CTFontGetDescent(font) + CTFontGetLeading(font))
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: glyph, attributes: [
                    .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
                ]))
                context.saveGState()
                context.setFillColor(UIColor.white.cgColor)
                context.translateBy(x: 0, y: baseline)
                context.scaleBy(x: 1, y: -1)
                context.textPosition = .zero
                CTLineDraw(line, context)
                context.restoreGState()
                context.setFillColor(UIColor.black.cgColor)
                context.fill(CGRect(x: 0, y: cellHeight - 2, width: box.width, height: 2))
            }, "參考沒有畫出 \(glyph)")
            print("[#879] \(size)pt \(glyph) 浮層 \(drawn) 參考 \(reference) 格子高 \(cellHeight)")
            #expect(abs(drawn.top - reference.top) < 0.5, "\(size)pt \(glyph) 上緣:浮層 \(drawn.top) 參考 \(reference.top)")
            #expect(abs(drawn.bottom - reference.bottom) < 0.5, "\(size)pt \(glyph) 下緣:浮層 \(drawn.bottom) 參考 \(reference.bottom)")
        }
    }

    /// 黑底白字畫一次,回傳有字跡的最上、最下緣(pt;以 4 倍解析度量)。
    private static func inkRows(size: CGSize, draw: (CGContext) -> Void) -> (top: CGFloat, bottom: CGFloat)? {
        let scale: CGFloat = 4
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.black.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            draw(renderer.cgContext)
        }
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let bitmap = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        bitmap.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        // CGContext 的記憶體第一列是圖的最上面。
        var rows: [Int] = []
        for row in 0 ..< height {
            let inked = (0 ..< width).contains { column in pixels[(row * width + column) * 4] > 96 }
            if inked { rows.append(row) }
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        return (CGFloat(first) / scale, CGFloat(last + 1) / scale)
    }
}
#endif
