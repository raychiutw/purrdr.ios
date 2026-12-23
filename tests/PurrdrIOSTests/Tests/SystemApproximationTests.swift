#if os(iOS)
@testable import PurrdrDesign
import Testing
import UIKit

/// 系統色來源的約值(對比測試與設計資料匯出用)要等於 iOS 實際解析出的值(#1595):四種外觀 × 一般與 elevated(深色 sheet),
/// 含半透明色的不透明度。`systemInDark` 只有深色是系統色。
@MainActor @Suite("系統色的約值")
struct SystemApproximationTests {
    nonisolated static let systemTokens = Token.allCases.filter {
        switch $0.spec.source {
        case .system, .systemInDark: true
        case .fixed, .alias, .faded: false
        }
    }

    /// 表格值刻意不等於系統色的:分隔線。系統的 `separator` 是半透明的,表格給不透明版(畫面上列按下時的底色就用它),
    /// 所以這裡記下系統色目前的實際值 (淺、深、淺色增加對比、深色增加對比),系統改了才紅。
    static let deliberatelyDifferent: [Token: [[Int]]] = [
        .separator: [[60, 60, 67, 31], [84, 84, 88, 128], [60, 60, 67, 31], [84, 84, 88, 128]],
    ]

    @Test("約值等於實際解析值", arguments: systemTokens)
    func approximationMatchesSystem(token: Token) {
        let color: SystemColor
        let darkOnly: Bool
        switch token.spec.source {
        case .system(let system, _, _, _): (color, darkOnly) = (system, false)
        case .systemInDark(let system, _, _, _): (color, darkOnly) = (system, true)
        case .fixed, .alias, .faded: return
        }
        let appearances = [(false, false), (true, false), (false, true), (true, true)]
        for (dark, high, elevated) in appearances.flatMap({ [($0.0, $0.1, false), ($0.0, $0.1, true)] }) where dark || !darkOnly {
            let traits = UITraitCollection { traits in
                traits.userInterfaceStyle = dark ? .dark : .light
                traits.accessibilityContrast = high ? .high : .normal
                traits.userInterfaceLevel = elevated ? .elevated : .base
            }
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            #expect(color.uiColor.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            let shade = elevated ? token.elevatedShade : token.shade, opacity = token.opacity
            let value = high ? (dark ? shade.darkHighContrast : shade.lightHighContrast) : (dark ? shade.dark : shade.light)
            let expectedAlpha = high ? (dark ? opacity.darkHighContrast : opacity.lightHighContrast) : (dark ? opacity.dark : opacity.light)
            let actual = [red, green, blue].map { Int(($0 * 255).rounded()) }
            if let recorded = Self.deliberatelyDifferent[token] {
                let index = (high ? 2 : 0) + (dark ? 1 : 0)
                #expect(actual + [Int((alpha * 255).rounded())] == recorded[index], "\(token.rawValue) dark=\(dark) high=\(high) elevated=\(elevated) 系統值變了")
                continue
            }
            let table = [value.red, value.green, value.blue].map { Int($0) }
            #expect(
                actual == table && abs(Int((alpha * 255).rounded()) - Int((expectedAlpha * 255).rounded())) <= 1,
                "\(token.rawValue) dark=\(dark) high=\(high) elevated=\(elevated):實際 \(actual) α\(Int((alpha * 255).rounded())),表格 \(table) α\(Int((expectedAlpha * 255).rounded()))")
        }
    }
}
#endif
