#if canImport(CoreText)
import CoreGraphics
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// Core Graphics 繪製器套用色票(#771);CI 的 macOS 跑。
@Suite("Mermaid 繪製器")
struct MermaidRendererTests {
    static let nodeSVG = """
    <svg viewBox="0 0 20 20" width="20" height="20" style="--_s:var(--pele-surface,#f3f3f3)">\
    <rect width="20" height="20" fill="var(--_s)"/></svg>
    """

    /// 畫到 sRGB 點陣(y 向下),回傳每個像素的 RGBA(0...255)。
    static func pixels(_ drawing: MermaidDrawing, palette: MermaidPalette, scale: Double = 1) -> (width: Int, bytes: [UInt8]) {
        let width = Int(drawing.size.width * scale)
        let height = Int(drawing.size.height * scale)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            MermaidRenderer.draw(drawing, palette: palette, in: context, size: CGSize(width: width, height: height))
        }
        return (width, bytes)
    }

    static func pixel(_ drawing: MermaidDrawing, palette: MermaidPalette, x: Int, y: Int, scale: Double = 1) -> [UInt8] {
        let (width, bytes) = pixels(drawing, palette: palette, scale: scale)
        let offset = (y * width + x) * 4
        return Array(bytes[offset..<offset + 4])
    }

    @Test("節點底色依深淺色換成色票")
    func fillsWithPaletteColor() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.nodeSVG)
        let light = MermaidPalette.standard(appearance: .light, increasedContrast: false)
        let dark = MermaidPalette.standard(appearance: .dark, increasedContrast: false)
        #expect(Self.pixel(drawing, palette: light, x: 10, y: 10) == [0xF3, 0xF3, 0xF3, 0xFF])
        #expect(Self.pixel(drawing, palette: dark, x: 10, y: 10) == [0x1C, 0x1C, 0x1E, 0xFF])
    }

    @Test("放大畫時整張圖跟著縮放，右下角也有填色")
    func scalesToTargetSize() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.nodeSVG)
        let dark = MermaidPalette.standard(appearance: .dark, increasedContrast: false)
        #expect(Self.pixel(drawing, palette: dark, x: 58, y: 58, scale: 3) == [0x1C, 0x1C, 0x1E, 0xFF])
    }

    @Test("文字用色票的前景色畫出來")
    func drawsTextWithForegroundColor() throws {
        let drawing = try MermaidDrawing.parse(svg: """
        <svg viewBox="0 0 40 40" width="40" height="40" fill="var(--pele-fg,#1f1f1f)">\
        <text x="20" y="30" text-anchor="middle" font-size="30">W</text></svg>
        """)
        let dark = MermaidPalette.standard(appearance: .dark, increasedContrast: false)
        let bytes = Self.pixels(drawing, palette: dark).bytes
        // 深色前景 #F2F2F7:字形筆畫裡有接近不透明的淺色像素。
        let opaqueLightPixels = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0 + 3] > 200 && bytes[$0] > 200 }
        #expect(opaqueLightPixels.count > 10)
    }
}
#endif
