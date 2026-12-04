@testable import PurrdrFeatures
import Testing

/// 共用頁內按鈕修飾的規格(#849、spec #848):膠囊、標準 50pt／最小寬 200pt、小型 34pt。
@Suite("頁內按鈕樣式")
struct InlineButtonStyleTests {
    @Test("標準高 50pt、最小寬 200pt;小型高 34pt、不設最小寬")
    func sizes() {
        #expect(InlineButtonSize.standard.height == 50)
        #expect(InlineButtonSize.standard.minWidth == 200)
        #expect(InlineButtonSize.compact.height == 34)
        #expect(InlineButtonSize.compact.minWidth == 0)
    }

    @Test("四種樣式都有:主要、次要、破壞性、破壞性次要")
    func kinds() {
        #expect(InlineButtonKind.allCases == [.primary, .secondary, .destructive, .destructiveSecondary])
    }

    @Test("樣式實作是膠囊形,內容區不用 Liquid Glass")
    func implementationIsCapsuleWithoutGlass() throws {
        let file = try SourceScan.file("InlineButtonStyle.swift")
        #expect(file.contains("Capsule()"))
        #expect(!file.contains(".glass"))
        #expect(!file.contains("glassProminent"))
    }
}
