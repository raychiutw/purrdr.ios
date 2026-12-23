#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// 數學式的字色走色票唯一解析入口,深淺與增加對比都跟著解析(#1596、#1610)。
@MainActor @Suite("數學式字色")
struct MathBlockColorTests {
    @Test("深淺 × 增加對比都跟著解析", arguments: [ColorScheme.light, .dark], [ColorSchemeContrast.standard, .increased])
    func followsAppearance(scheme: ColorScheme, contrast: ColorSchemeContrast) {
        // `ink` 是系統色,四種外觀分不開;換成四個不同的值才驗得出真的照增加對比解析。
        var spec = Token.ink.tableSpec
        spec.source = .fixed(Shade(0x010203, 0x040506, 0x070809, 0x0A0B0C))
        spec.elevated = nil
        TokenOverride.$specs.withValue([.ink: spec]) {
            let color = MathLabel.textColor(base: UITraitCollection(), colorScheme: scheme, contrast: contrast)
            let want = switch (scheme, contrast) {
            case (.dark, .increased): "10 11 12 255"
            case (.dark, _): "4 5 6 255"
            case (_, .increased): "7 8 9 255"
            default: "1 2 3 255"
            }
            #expect(TokenOverrideTests.rgb(color) == want)
        }
    }
}
#endif
