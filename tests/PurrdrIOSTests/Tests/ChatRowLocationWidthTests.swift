#if os(iOS)
import PurrdrAgentFeatures
import SwiftUI
import Testing
import UIKit

@testable import PurrdrFeatures

/// 聊天列第二行「主機 · Workspace」的真實版面(#1255):窄寬度下主機的寬度不縮、Workspace 先被截;
/// 輔助使用字級(AX5)加 12 字主機不超出列寬、不被裁切。把真的視圖放進 UIWindow 量文字寬度(`ChatRowLocationView.probe`)。
@Suite(.serialized)
@MainActor
struct ChatRowLocationWidthTests {
    private final class Box {
        var host: CGFloat = 0
        var workspace: CGFloat = 0
    }

    private static let location = ChatRowLocation(hostName: "ray-mac-mini", workspace: "purrdr.ios-fulltest-with-a-very-long-workspace-name")

    private func measure(width: CGFloat, size: DynamicTypeSize) async -> (host: CGFloat, workspace: CGFloat) {
        let box = Box()
        let view = ChatRowLocationView(
            location: Self.location, isStacked: size.isAccessibilitySize,
            probe: { part, value in
                switch part {
                case .host: box.host = value
                case .workspace: box.workspace = value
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
        // 等兩個部位的寬度連續兩次相同才返回(排版過程可能先回報過渡值);最多 60 輪。
        var previous: (CGFloat, CGFloat)?
        for _ in 0..<60 {
            try? await chatListPause(.milliseconds(30))
            host.view.layoutIfNeeded()
            let current = (box.host, box.workspace)
            if current.0 > 0, current.1 > 0, let previous, previous == current { break }
            previous = current
        }
        window.isHidden = true
        return (box.host, box.workspace)
    }

    @Test("窄寬度:主機寬度與寬鬆時相同(不縮),Workspace 被截得比完整短,兩者加起來不超過列寬")
    func narrowWidthTruncatesWorkspaceFirst() async {
        let wide = await measure(width: 700, size: .large)
        #expect(wide.host > 0 && wide.workspace > 0, "量不到寬度:\(wide)")
        let narrow = await measure(width: 170, size: .large)
        #expect(abs(narrow.host - wide.host) < 0.5, "主機被壓縮:\(narrow.host) < \(wide.host)")
        #expect(narrow.workspace < wide.workspace - 20, "Workspace 沒有被截:\(narrow.workspace) vs \(wide.workspace)")
        #expect(narrow.host + narrow.workspace <= 170.5, "超出列寬:\(narrow)")
    }

    @Test("AX5 加 12 字主機:主機與 Workspace 都不超出列寬(不被裁切)")
    func accessibilityFiveStaysInsideRow() async {
        let width: CGFloat = 300
        let ax5 = await measure(width: width, size: .accessibility5)
        #expect(ax5.host > 0, "量不到主機寬度")
        #expect(ax5.host <= width + 0.5, "AX5 的主機超出列寬:\(ax5.host)")
        #expect(ax5.workspace <= width + 0.5, "AX5 的 Workspace 超出列寬:\(ax5.workspace)")
    }
}
#endif
