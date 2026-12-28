#if os(iOS)
import PurrdrAgentFeatures
import SwiftUI
import Testing
import UIKit

@testable import PurrdrFeatures

/// 聊天列第二行「主機 · 標籤」的真實版面(#1701):一般寬度標籤完整、窄寬度下主機的寬度不縮、標籤先被截;
/// 輔助使用字級(AX5)加 12 字主機不超出列寬,標籤完整。把真的視圖放進 UIWindow 量文字寬度(`ChatRowLocationView.probe`)。
@Suite(.serialized)
@MainActor
struct ChatRowLocationWidthTests {
    private final class Box {
        var host: CGFloat = 0
        var source: CGFloat = 0
    }

    private static let location = ChatRowLocation(hostName: "ray-mac-mini", source: "herdr")

    private func measure(width: CGFloat, size: DynamicTypeSize) async -> (host: CGFloat, source: CGFloat) {
        let box = Box()
        let view = ChatRowLocationView(
            location: Self.location, isStacked: size.isAccessibilitySize,
            probe: { part, value in
                switch part {
                case .host: box.host = value
                case .source: box.source = value
                }
            }
        )
        .frame(width: width, alignment: .leading)
        .dynamicTypeSize(size)
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 800))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        await Settling.wait(window: window, pending: { box.host > 0 && box.source > 0 ? [] : ["寬度還沒回報"] }) {
            ["\(box.host) \(box.source)"]
        }
        window.isHidden = true
        return (box.host, box.source)
    }

    @Test("最窄機型的列放得下完整的標籤;更窄時先截標籤,主機不縮")
    func hostKeepsItsWidth() async {
        let wide = await measure(width: 700, size: .large)
        #expect(wide.host > 0 && wide.source > 0, "量不到寬度:\(wide)")
        let phone = await measure(width: 260, size: .large)
        #expect(abs(phone.source - wide.source) < 0.5, "標籤被截:\(phone.source) < \(wide.source)")
        let narrow = await measure(width: wide.host + 30, size: .large)
        #expect(abs(narrow.host - wide.host) < 0.5, "主機被壓縮:\(narrow.host) < \(wide.host)")
        #expect(narrow.source < wide.source, "標籤沒有被截:\(narrow.source)")
    }

    @Test("AX5 加 12 字主機:不超出列寬,標籤完整")
    func accessibilityFiveKeepsTheTag() async {
        let wide = await measure(width: 2000, size: .accessibility5)
        let row = await measure(width: 300, size: .accessibility5)
        #expect(row.host > 0 && row.host <= 300.5, "AX5 的主機超出列寬:\(row.host)")
        #expect(abs(row.source - wide.source) < 0.5, "AX5 的標籤被截:\(row.source) < \(wide.source)")
    }
}
#endif
