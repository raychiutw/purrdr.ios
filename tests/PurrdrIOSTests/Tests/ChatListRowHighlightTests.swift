#if os(iOS)
import SwiftUI
import PurrdrDesign
import Testing
import UIKit
@testable import PurrdrFeatures

/// 聊天列自訂列底(#1558)後,點按列仍要看得到系統高亮。`systemDefault` 是對照組,驗量法本身有效。
@MainActor
@Suite("聊天列點按高亮", .serialized)
struct ChatListRowHighlightTests {
    enum Background: CaseIterable { case systemDefault, chatList, plainList }

    private struct Rows: View {
        let background: Background

        var body: some View {
            NavigationStack {
                switch background {
                case .systemDefault: List { link }
                case .chatList: List { link.listRow() }.appContainer(.groupedList)
                case .plainList: List { link.listRow() }.appSheetList()
                }
            }
        }

        private var link: some View {
            NavigationLink(value: 1) { Color.clear.frame(height: 60) }
        }
    }

    private func firstCell(in view: UIView) -> UICollectionViewCell? {
        if let cell = view as? UICollectionViewCell { return cell }
        return view.subviews.lazy.compactMap { firstCell(in: $0) }.first
    }

    /// 列左側(沒有文字與箭頭處)的顏色。
    private func color(of cell: UICollectionViewCell) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: -40, y: -cell.bounds.midY)
        cell.layer.render(in: context)
        return pixel
    }

    /// 等列出現、而且列底顏色不再變。
    private func settle(_ window: UIWindow) async {
        await Settling.wait(window: window, pending: { firstCell(in: window) == nil ? ["列還沒出現"] : [] }) {
            firstCell(in: window).map { ["\(color(of: $0))"] } ?? []
        }
    }

    @Test("點按(highlighted)時列底換成看得出來的不透明色", arguments: [Background.systemDefault, .chatList], [UIUserInterfaceStyle.light, .dark])
    func highlightChangesRow(background: Background, style: UIUserInterfaceStyle) async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: Rows(background: background))
        window.isHidden = false
        defer { window.isHidden = true }
        await settle(window)
        let cell = try #require(firstCell(in: window))
        let normal = color(of: cell)
        cell.isHighlighted = true
        cell.setNeedsUpdateConfiguration()
        await settle(window)
        let highlighted = color(of: cell)
        print("highlight \(background) \(style.rawValue): normal \(normal) highlighted \(highlighted)")
        #expect(highlighted[3] == 255, "\(background) \(style.rawValue): \(highlighted)")
        #expect(abs(Int(normal[0]) - Int(highlighted[0])) >= 20, "\(background) \(style.rawValue): \(normal) → \(highlighted)")
    }

    struct Look: Sendable {
        var background: Background
        var style: UIUserInterfaceStyle
        var highContrast = false
        var elevated = false
        /// 列底(紅色頻道);列底的層次與增加對比在 UIKit 解析,`swift test` 看不到。
        var normal: UInt8
    }

    @Test("列底依外觀、增加對比與 elevated 層次解析,按下看得出來", arguments: [
        Look(background: .chatList, style: .light, highContrast: true, normal: 0xFF),
        Look(background: .chatList, style: .dark, elevated: true, normal: 0x26),
        Look(background: .chatList, style: .dark, highContrast: true, elevated: true, normal: 0x2E),
        Look(background: .plainList, style: .light, highContrast: true, normal: 0xEB),
        Look(background: .plainList, style: .dark, elevated: true, normal: 0x26),
    ])
    func surfaceResolves(look: Look) async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        window.overrideUserInterfaceStyle = look.style
        window.traitOverrides.accessibilityContrast = look.highContrast ? .high : .normal
        window.traitOverrides.userInterfaceLevel = look.elevated ? .elevated : .base
        window.rootViewController = UIHostingController(rootView: Rows(background: look.background))
        window.isHidden = false
        defer { window.isHidden = true }
        await settle(window)
        let cell = try #require(firstCell(in: window))
        let normal = color(of: cell)
        cell.isHighlighted = true
        cell.setNeedsUpdateConfiguration()
        await settle(window)
        let highlighted = color(of: cell)
        print("surface \(look.background) \(look.style.rawValue) hc=\(look.highContrast) elevated=\(look.elevated): \(normal) → \(highlighted)")
        #expect(abs(Int(normal[0]) - Int(look.normal)) <= 1, "\(normal)")
        #expect(abs(Int(normal[0]) - Int(highlighted[0])) >= 16, "\(normal) → \(highlighted)")
    }
}
#endif
