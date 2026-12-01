#if os(iOS)
import Testing
import UIKit
@testable import PurrdrFeatures

/// PROTOTYPE #766(可丟):同一段文字換手時 UILabel 與 UITextView 的高度與字的位置是否一致。
/// 每個組合印一行 `[proto766-layout]`;`tuned` 是原型實際用的設定(UITextView 內距歸零、明確斷行策略)。
@Suite(.serialized)
@MainActor
struct Prototype766LayoutComparisonTests {
    private static let widths: [CGFloat] = [280, 320, 343, 358, 398, 700]
    private static let sizeCategories: [UIContentSizeCategory] = [.large, .extraExtraExtraLarge, .accessibilityLarge, .accessibilityExtraExtraExtraLarge]
    private static let rows = Array(0..<Prototype766Corpus.templates.count)

    private static func measureAll(settings: Prototype766TextSettings) -> [(String, Prototype766LayoutComparison.Result)] {
        var results: [(String, Prototype766LayoutComparison.Result)] = []
        for category in sizeCategories {
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            for width in widths {
                for row in rows {
                    let text = Prototype766Corpus.attributed(row: row, traits: traits, color: .black, settings: settings)
                    let result = Prototype766LayoutComparison.compare(text, width: width, settings: settings)
                    let key = "settings=\(settings) size=\(category.rawValue) width=\(Int(width)) row=\(row)"
                    print("[proto766-layout] \(key) \(result) match=\(result.matches ? 1 : 0)")
                    results.append((key, result))
                }
            }
        }
        return results
    }

    @Test("量測:兩種設定在各字級、寬度、語料下的高度差與像素位移(只印,不判定)", arguments: [Prototype766TextSettings.naive, .tuned])
    func measuresEveryCombination(settings: Prototype766TextSettings) {
        let results = Self.measureAll(settings: settings)
        let rendered = results.filter { $0.1.textViewRendered }.count
        let matching = results.filter { $0.1.matches }.count
        let maxDelta = results.map { abs($0.1.heightDelta) }.max() ?? 0
        print("[proto766-layout-summary] settings=\(settings) combos=\(results.count) rendered=\(rendered) match=\(matching) maxHeightDelta=\(maxDelta)")
        #expect(rendered == results.count, "layer.render 抓不到 UITextView 的字,像素比對不可信")
    }

    @Test("判定:tuned 設定下換手不改高度、字不移動(紅燈表示互換會造成位移)")
    func tunedSettingsMatchPixelForPixel() {
        let mismatches = Self.measureAll(settings: .tuned).filter { !$0.1.matches }
        #expect(mismatches.isEmpty, "\(mismatches.count) 個組合不一致:\n\(mismatches.prefix(20).map { "\($0.0) \($0.1)" }.joined(separator: "\n"))")
    }
}
#endif
