#if canImport(UIKit)
import CoreGraphics
import CoreText
import PurrdrCore
import UIKit

/// 把 Mermaid 繪製指令畫成 Core Graphics(#771):解析與色票代換都在 PurrdrCore,這裡只套用結果。
public enum MermaidRenderer {
    /// 依外觀與「增加對比」取得色票;`background` 是圖所在的底色。
    public static func palette(for traits: UITraitCollection, background: UIColor? = nil) -> MermaidPalette {
        let appearance: MermaidAppearance = traits.userInterfaceStyle == .dark ? .dark : .light
        let palette = MermaidPalette.standard(appearance: appearance, increasedContrast: traits.accessibilityContrast == .high)
        guard let background else { return palette }
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard background.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return palette
        }
        return palette.replacingBackground(MermaidRGBA(red: red, green: green, blue: blue, alpha: alpha))
    }

    /// 畫成圖片;`scale` 放大時用較高的值，線條與字才不會糊。
    public static func image(_ drawing: MermaidDrawing, palette: MermaidPalette, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let size = CGSize(width: drawing.size.width, height: drawing.size.height)
        return UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            draw(drawing, palette: palette, in: rendererContext.cgContext)
        }
    }

    /// 畫到 UIKit 座標系(y 向下)的 context,範圍是 `drawing.size`。
    public static func draw(_ drawing: MermaidDrawing, palette: MermaidPalette, in context: CGContext) {
        let viewBox = drawing.viewBox
        guard viewBox.width > 0, viewBox.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: drawing.size.width / viewBox.width, y: drawing.size.height / viewBox.height)
        context.translateBy(x: -viewBox.x, y: -viewBox.y)
        for command in drawing.commands {
            switch command {
            case .shape(let shape):
                draw(shape, palette: palette, in: context)
            case .text(let text):
                draw(text, palette: palette, in: context)
            }
        }
    }

    private static func draw(_ shape: MermaidShape, palette: MermaidPalette, in context: CGContext) {
        let path = CGMutablePath()
        for segment in shape.segments {
            switch segment {
            case .move(let point):
                path.move(to: cgPoint(point))
            case .line(let point):
                path.addLine(to: cgPoint(point))
            case .quad(let control, let end):
                path.addQuadCurve(to: cgPoint(end), control: cgPoint(control))
            case .cubic(let control1, let control2, let end):
                path.addCurve(to: cgPoint(end), control1: cgPoint(control1), control2: cgPoint(control2))
            case .close:
                path.closeSubpath()
            }
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(cgTransform(shape.transform))
        if let fill = palette.resolve(shape.fill) {
            context.addPath(path)
            context.setFillColor(cgColor(fill))
            context.fillPath()
        }
        if let stroke = palette.resolve(shape.stroke), shape.strokeWidth > 0 {
            context.addPath(path)
            context.setStrokeColor(cgColor(stroke))
            context.setLineWidth(shape.strokeWidth)
            let lineCap: CGLineCap = switch shape.lineCap {
            case .butt: .butt
            case .round: .round
            case .square: .square
            }
            let lineJoin: CGLineJoin = switch shape.lineJoin {
            case .miter: .miter
            case .round: .round
            case .bevel: .bevel
            }
            context.setLineCap(lineCap)
            context.setLineJoin(lineJoin)
            if !shape.dashPattern.isEmpty {
                context.setLineDash(phase: 0, lengths: shape.dashPattern.map { CGFloat($0) })
            }
            context.strokePath()
        }
    }

    private static func draw(_ text: MermaidText, palette: MermaidPalette, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(cgTransform(text.transform))
        // y 向下的 context 要把字形翻正。
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for line in text.lines {
            let content = NSMutableAttributedString()
            for span in line.spans {
                content.append(NSAttributedString(string: span.text, attributes: attributes(span, palette: palette)))
            }
            let typesetLine = CTLineCreateWithAttributedString(content)
            let width = CTLineGetTypographicBounds(typesetLine, nil, nil, nil)
            let startX: Double = switch line.anchor {
            case .start: line.origin.x
            case .middle: line.origin.x - width / 2
            case .end: line.origin.x - width
            }
            context.textPosition = CGPoint(x: startX, y: line.origin.y)
            CTLineDraw(typesetLine, context)
        }
    }

    private static func attributes(_ span: MermaidTextSpan, palette: MermaidPalette) -> [NSAttributedString.Key: Any] {
        let weight: UIFont.Weight = span.isBold ? .bold : .regular
        var font = span.isMonospaced
            ? UIFont.monospacedSystemFont(ofSize: span.fontSize, weight: weight)
            : UIFont.systemFont(ofSize: span.fontSize, weight: weight)
        if span.isItalic, let italic = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: italic, size: span.fontSize)
        }
        // 直接交給 CTLineDraw,顏色用 Core Text 的鍵與 CGColor。
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font as CTFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor(palette.resolve(span.fill) ?? MermaidRGBA(red: 0, green: 0, blue: 0, alpha: 0)),
        ]
        if span.isUnderlined {
            attributes[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = NSNumber(value: CTUnderlineStyle.single.rawValue)
        }
        return attributes
    }

    private static func cgPoint(_ point: MermaidPoint) -> CGPoint {
        CGPoint(x: point.x, y: point.y)
    }

    private static func cgTransform(_ transform: MermaidTransform) -> CGAffineTransform {
        CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: transform.tx, ty: transform.ty)
    }

    private static func cgColor(_ rgba: MermaidRGBA) -> CGColor {
        CGColor(srgbRed: rgba.red, green: rgba.green, blue: rgba.blue, alpha: rgba.alpha)
    }
}
#endif
