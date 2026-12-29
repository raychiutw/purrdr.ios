#if os(iOS)
import Testing
import UIKit
@testable import PurrdrFeatures

/// 動畫診斷(#1713):掛在任何一層圖層上的動畫都要列得出類別與鍵。
@Suite
@MainActor
struct LayerAnimationReportTests {
    private final class Spinner: UIView {}

    @Test("列出 view 與沒有 view 的子圖層上的動畫;沒有動畫就是空的")
    func listsRemainingAnimations() {
        let root = UIView()
        let spinner = Spinner()
        let bare = CALayer()
        root.addSubview(spinner)
        spinner.layer.addSublayer(bare)
        #expect(LayerAnimationReport.lines(in: root.layer).isEmpty)

        let spin = CABasicAnimation(keyPath: "opacity")
        spin.repeatCount = .infinity
        spinner.layer.add(spin, forKey: "spin")
        let slide = CABasicAnimation(keyPath: "position")
        slide.duration = 2.5
        bare.add(slide, forKey: "slide")

        let lines = LayerAnimationReport.lines(in: root.layer)
        #expect(lines.contains { $0.contains("Spinner") && $0.contains("spin") && $0.contains("repeats forever") })
        #expect(lines.contains { $0.contains("CALayer") && $0.contains("slide") })
        #expect(lines.count == 2)
        // 系統常駐的配對動畫要能和真的沒結束的動畫分開:帶類別與長度。
        #expect(lines.contains { $0.contains("spin") && $0.contains("CABasicAnimation") })
        #expect(lines.contains { $0.contains("slide") && $0.contains("2.5s") })
    }
}
#endif
