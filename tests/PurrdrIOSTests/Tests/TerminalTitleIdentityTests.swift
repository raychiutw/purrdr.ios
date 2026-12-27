#if os(iOS)
@testable import PurrdrFeatures
import SwiftUI
import Testing
import UIKit

/// 來源關閉或重開時,終端機頁會在「有聊天可切」與「沒有」之間翻轉;畫面重建會丟掉已畫的內容,閒置時一直空白(#1607)。
@MainActor
@Suite(.serialized)
struct TerminalTitleIdentityTests {
    final class Made { var count = 0 }

    struct Probe: UIViewRepresentable {
        let made: Made
        func makeUIView(context: Context) -> UIView {
            made.count += 1
            return UIView()
        }
        func updateUIView(_ view: UIView, context: Context) {}
    }

    @Test("標題的樣式翻轉時,底下的終端機畫面不重建")
    func switchingTitleKeepsContent() {
        let made = Made()
        func page(isChatMode: Bool) -> some View {
            Probe(made: made).modifier(TerminalNavigationTitle(isChatMode: isChatMode, title: "claude", connectionText: "Connected"))
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        let host = UIHostingController(rootView: page(isChatMode: true))
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        #expect(made.count == 1)

        for isChatMode in [false, true] {
            host.rootView = page(isChatMode: isChatMode)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
        }

        #expect(made.count == 1)
    }
}
#endif
