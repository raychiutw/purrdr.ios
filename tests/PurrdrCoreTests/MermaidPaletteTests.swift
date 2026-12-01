import Foundation
import PurrdrCore
import Testing

/// pele 主題色票換成 app 的深淺色(#771)。
@Suite("Mermaid 色票代換")
struct MermaidPaletteTests {
    static let lineToken = MermaidColor.token("line", fallback: .rgba(MermaidRGBA(hex: 0x1F1F1F)))

    @Test("淺色沿用 pele 預設;深色把線條換淺、底色換深")
    func swapsTokensByAppearance() {
        let light = MermaidPalette.standard(appearance: .light, increasedContrast: false)
        let dark = MermaidPalette.standard(appearance: .dark, increasedContrast: false)

        #expect(light.resolve(Self.lineToken) == MermaidRGBA(hex: 0x1F1F1F))
        #expect(light.resolve(.token("surface", fallback: nil)) == MermaidRGBA(hex: 0xF3F3F3))
        #expect(dark.resolve(Self.lineToken) == MermaidRGBA(hex: 0xE5E5EA))
        #expect(dark.resolve(.token("fg", fallback: nil)) == MermaidRGBA(hex: 0xF2F2F7))
        #expect(dark.resolve(.token("bg", fallback: nil)) == MermaidRGBA(hex: 0x000000))
        #expect(dark.resolve(.token("surface", fallback: nil)) == MermaidRGBA(hex: 0x1C1C1E))
    }

    @Test("增加對比時，次要文字與框線更接近前景色")
    func increasedContrastStrengthensMutedColors() {
        let light = MermaidPalette.standard(appearance: .light, increasedContrast: true)
        let dark = MermaidPalette.standard(appearance: .dark, increasedContrast: true)

        #expect(light.resolve(.token("border", fallback: nil)) == MermaidRGBA(hex: 0x3A3A3C))
        #expect(light.resolve(.token("fg", fallback: nil)) == MermaidRGBA(hex: 0x000000))
        #expect(dark.resolve(.token("muted", fallback: nil)) == MermaidRGBA(hex: 0xD1D1D6))
        #expect(dark.resolve(.token("line", fallback: nil)) == MermaidRGBA(hex: 0xFFFFFF))
    }

    @Test("色票表沒有的名稱用 pele 給的預設值;連預設都沒有就用前景色")
    func unknownTokensUseFallback() {
        let dark = MermaidPalette.standard(appearance: .dark, increasedContrast: false)

        #expect(dark.resolve(.token("series-1", fallback: .rgba(MermaidRGBA(hex: 0x4C78A8)))) == MermaidRGBA(hex: 0x4C78A8))
        #expect(dark.resolve(.token("no-such-token", fallback: nil)) == MermaidRGBA(hex: 0xF2F2F7))
    }

    @Test("使用者自訂的顏色在深淺色都不變")
    func literalColorsStayTheSame() {
        let userFill = MermaidRGBA(hex: 0xFF99FF)
        for appearance in [MermaidAppearance.light, .dark] {
            let palette = MermaidPalette.standard(appearance: appearance, increasedContrast: false)
            #expect(palette.resolve(.rgba(userFill)) == userFill)
        }
    }

    @Test("color-mix 在 sRGB 依比例混合代換後的顏色")
    func mixesResolvedColors() {
        let palette = MermaidPalette(tokens: [
            "surface-alt": MermaidRGBA(red: 0.8, green: 0.4, blue: 0),
            "bg": MermaidRGBA(red: 0, green: 0, blue: 0.4),
        ])

        let mixed = palette.resolve(.mix(.token("surface-alt", fallback: nil), firstWeight: 0.75, .token("bg", fallback: nil)))

        #expect(abs(mixed.red - 0.6) < 0.0001)
        #expect(abs(mixed.green - 0.3) < 0.0001)
        #expect(abs(mixed.blue - 0.1) < 0.0001)
        #expect(mixed.alpha == 1)
    }

    @Test("填色的不透明度乘進 alpha;none 不畫")
    func resolvesPaint() {
        let light = MermaidPalette.standard(appearance: .light, increasedContrast: false)

        #expect(light.resolve(MermaidPaint.none) == nil)
        #expect(light.resolve(.color(Self.lineToken, opacity: 0.5)) == MermaidRGBA(hex: 0x1F1F1F, alpha: 0.5))
        #expect(light.resolve(.color(.rgba(MermaidRGBA(hex: 0xFF0000, alpha: 0.5)), opacity: 0.5)) == MermaidRGBA(hex: 0xFF0000, alpha: 0.25))
    }

    @Test("底色可換成所在泡泡的顏色，其他色票不變")
    func replacesBackground() {
        let bubble = MermaidRGBA(hex: 0x1C1C1E)
        let palette = MermaidPalette.standard(appearance: .dark, increasedContrast: false).replacingBackground(bubble)

        #expect(palette.resolve(.token("bg", fallback: nil)) == bubble)
        #expect(palette.resolve(Self.lineToken) == MermaidRGBA(hex: 0xE5E5EA))
    }
}
