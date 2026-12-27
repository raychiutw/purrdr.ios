#if os(iOS)
import SwiftUI
import Testing
@testable import PurrdrDesign
import UIKit
@testable import PurrdrFeatures

/// 開關是大面積填色:系統 tint 改成深綠後,開啟底色仍是 App 綠(#1596)。
@Suite(.serialized)
@MainActor
struct SwitchTintTests {
    @Test("淺色的開關開啟底色是 App 綠,不跟系統 tint 變深", arguments: [false, true])
    func switchStaysAppGreen(insideTintedContent: Bool) async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: Group {
            if insideTintedContent {
                Toggle("x", isOn: .constant(true)).tint(.palette(.accentText)).appAppearance()
            } else {
                List { Toggle("x", isOn: .constant(true)) }.appAppearance()
            }
        })
        window.isHidden = false
        defer { window.isHidden = true }
        await Settling.wait(window: window, pending: { first(UISwitch.self, in: window) == nil ? ["開關還沒出現"] : [] }) {
            [first(UISwitch.self, in: window)?.onTintColor?.description ?? ""]
        }
        let control = try #require(first(UISwitch.self, in: window))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let tint = try #require(control.onTintColor).resolvedColor(with: control.traitCollection)
        tint.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #expect([red, green, blue].map { Int(($0 * 255).rounded()) } == [0x6D, 0xB1, 0x9A])
    }

    private func first<V: UIView>(_ type: V.Type, in view: UIView) -> V? {
        if let found = view as? V { return found }
        return view.subviews.lazy.compactMap { first(type, in: $0) }.first
    }
}
#endif
