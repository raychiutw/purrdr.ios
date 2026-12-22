#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 聊天列自訂列底(#1558)後,點按列仍要看得到系統高亮。`systemDefault` 是對照組,驗量法本身有效。
@MainActor
@Suite("聊天列點按高亮", .serialized)
struct ChatListRowHighlightTests {
    enum Background: CaseIterable { case systemDefault, chatList }

    private struct Rows: View {
        let background: Background

        var body: some View {
            NavigationStack {
                List {
                    switch background {
                    case .systemDefault: link
                    case .chatList: link.chatListRowSurface()
                    }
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

    @Test("點按(highlighted)時列底換成看得出來的不透明色", arguments: Background.allCases, [UIUserInterfaceStyle.light, .dark])
    func highlightChangesRow(background: Background, style: UIUserInterfaceStyle) async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: Rows(background: background))
        window.isHidden = false
        defer { window.isHidden = true }
        try await chatListPause(.milliseconds(500))
        let cell = try #require(firstCell(in: window))
        let normal = color(of: cell)
        cell.isHighlighted = true
        cell.setNeedsUpdateConfiguration()
        try await chatListPause(.milliseconds(500))
        let highlighted = color(of: cell)
        print("highlight \(background) \(style.rawValue): normal \(normal) highlighted \(highlighted)")
        #expect(highlighted[3] == 255, "\(background) \(style.rawValue): \(highlighted)")
        #expect(abs(Int(normal[0]) - Int(highlighted[0])) >= 20, "\(background) \(style.rawValue): \(normal) → \(highlighted)")
    }
}
#endif
