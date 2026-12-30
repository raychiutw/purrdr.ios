#if os(iOS) && DEBUG
import SwiftUI
import UIKit

/// UI 測試等不到動畫結束時的診斷(#1713):列出圖層樹上還掛著的動畫。只在 Debug 版,正式版不帶。
enum LayerAnimationReport {
    /// 每個還有動畫的圖層一行:所屬 view(或圖層)類別與每個動畫鍵。
    @MainActor
    static func lines(in root: CALayer) -> [String] {
        var lines: [String] = []
        let keys = root.animationKeys() ?? []
        if !keys.isEmpty {
            let owner = (root.delegate as? UIView).map { String(describing: type(of: $0)) } ?? String(describing: type(of: root))
            let described = keys.map { key in
                guard let animation = root.animation(forKey: key) else { return key }
                let repeats = animation.repeatCount == .infinity ? ", repeats forever" : ""
                return "\(key) (\(type(of: animation)), \(animation.duration)s\(repeats))"
            }
            lines.append("\(owner): \(described.joined(separator: ", "))")
        }
        for child in root.sublayers ?? [] { lines += Self.lines(in: child) }
        return lines
    }
}

/// 掛在畫面角落的診斷元素(`testing.animations`):值在 UI 測試查詢時才計算,平常不做任何事。
public struct LayerAnimationProbe: UIViewRepresentable {
    public init() {}

    public func makeUIView(context: Context) -> UIView { ProbeView() }
    public func updateUIView(_ view: UIView, context: Context) {}
    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        CGSize(width: 1, height: 1)
    }

    private final class ProbeView: UIView {
        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = true
            accessibilityIdentifier = "testing.animations"
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:)") }

        override var accessibilityValue: String? {
            get {
                let windows = window?.windowScene?.windows ?? []
                let lines = windows.flatMap { LayerAnimationReport.lines(in: $0.layer) }
                return lines.isEmpty ? "沒有圖層動畫" : lines.joined(separator: "; ")
            }
            set {}
        }
    }
}
#endif
