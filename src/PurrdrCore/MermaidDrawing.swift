import Foundation

/// pele 輸出的 SVG 解析成的繪製指令(#771):形狀一律轉成路徑，顏色保留主題色票，等色票代換時才決定。
public struct MermaidDrawing: Sendable, Equatable {
    /// 圖的顯示寬高(SVG 的 `width`／`height`)。
    public var size: MermaidSize
    /// 繪製座標系(SVG 的 `viewBox`);沒有時與 `size` 相同、原點為 0。
    public var viewBox: MermaidRect
    /// 依文件順序排列，後面的蓋在前面。
    public var commands: [MermaidDrawCommand]

    /// 建立繪製結果。
    public init(size: MermaidSize, viewBox: MermaidRect, commands: [MermaidDrawCommand]) {
        self.size = size
        self.viewBox = viewBox
        self.commands = commands
    }
}

/// 寬高。
public struct MermaidSize: Sendable, Equatable {
    public var width: Double
    public var height: Double

    /// 建立寬高。
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// 矩形。
public struct MermaidRect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    /// 建立矩形。
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// 座標點。
public struct MermaidPoint: Sendable, Equatable {
    public var x: Double
    public var y: Double

    /// 建立座標點。
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

/// 2D 仿射變形，欄位意義同 `CGAffineTransform`:x' = a·x + c·y + tx,y' = b·x + d·y + ty。
public struct MermaidTransform: Sendable, Equatable {
    public var a: Double
    public var b: Double
    public var c: Double
    public var d: Double
    public var tx: Double
    public var ty: Double

    /// 建立仿射變形。
    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.tx = tx
        self.ty = ty
    }

    /// 不變形。
    public static let identity = MermaidTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

    /// 平移。
    public static func translation(_ x: Double, _ y: Double) -> MermaidTransform {
        MermaidTransform(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y)
    }

    /// 以原點為中心旋轉(角度，順時針為正，同 SVG)。
    public static func rotation(degrees: Double) -> MermaidTransform {
        let radians = degrees * .pi / 180
        return MermaidTransform(a: cos(radians), b: sin(radians), c: -sin(radians), d: cos(radians), tx: 0, ty: 0)
    }

    /// 縮放。
    public static func scale(_ x: Double, _ y: Double) -> MermaidTransform {
        MermaidTransform(a: x, b: 0, c: 0, d: y, tx: 0, ty: 0)
    }

    /// 先套 `inner` 再套自己(SVG 外層 transform 乘上內層)。
    public func concatenating(_ inner: MermaidTransform) -> MermaidTransform {
        MermaidTransform(
            a: a * inner.a + c * inner.b,
            b: b * inner.a + d * inner.b,
            c: a * inner.c + c * inner.d,
            d: b * inner.c + d * inner.d,
            tx: a * inner.tx + c * inner.ty + tx,
            ty: b * inner.tx + d * inner.ty + ty
        )
    }

    /// 變形一個點。
    public func applied(to point: MermaidPoint) -> MermaidPoint {
        MermaidPoint(a * point.x + c * point.y + tx, b * point.x + d * point.y + ty)
    }
}

/// 一道繪製指令。
public enum MermaidDrawCommand: Sendable, Equatable {
    case shape(MermaidShape)
    case text(MermaidText)
}

/// 路徑片段，座標一律是絕對座標(相對指令、H/V、S/T、弧線都已轉換)。
public enum MermaidPathSegment: Sendable, Equatable {
    case move(MermaidPoint)
    case line(MermaidPoint)
    case quad(control: MermaidPoint, to: MermaidPoint)
    case cubic(control1: MermaidPoint, control2: MermaidPoint, to: MermaidPoint)
    case close
}

/// 顏色:RGBA 各 0...1。
public struct MermaidRGBA: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    /// 建立顏色。
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 由 0xRRGGBB 建立。
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// 尚未代換的顏色：主題色票(`--pele-*`)留到色票代換時才決定。
public indirect enum MermaidColor: Sendable, Equatable {
    case rgba(MermaidRGBA)
    /// `var(--pele-line,#1f1f1f)`:名稱不含 `--`。
    case token(String, fallback: MermaidColor?)
    /// `color-mix(in srgb, first percent%, second)`:`firstWeight` 為 0...1。
    case mix(MermaidColor, firstWeight: Double, MermaidColor)
}

/// 填色或筆畫。
public enum MermaidPaint: Sendable, Equatable {
    case none
    /// `opacity` 是 `fill-opacity`／`stroke-opacity` 與 `opacity` 的乘積。
    case color(MermaidColor, opacity: Double)
}

/// 線端。
public enum MermaidLineCap: Sendable, Equatable {
    case butt, round, square
}

/// 線段接合。
public enum MermaidLineJoin: Sendable, Equatable {
    case miter, round, bevel
}

/// 一個形狀(path、rect、circle、ellipse、polygon、polyline、line 都轉成路徑)。
public struct MermaidShape: Sendable, Equatable {
    public var segments: [MermaidPathSegment]
    public var transform: MermaidTransform
    public var fill: MermaidPaint
    public var stroke: MermaidPaint
    public var strokeWidth: Double
    public var dashPattern: [Double]
    public var lineCap: MermaidLineCap
    public var lineJoin: MermaidLineJoin

    /// 建立形狀。
    public init(
        segments: [MermaidPathSegment], transform: MermaidTransform, fill: MermaidPaint, stroke: MermaidPaint,
        strokeWidth: Double, dashPattern: [Double], lineCap: MermaidLineCap, lineJoin: MermaidLineJoin
    ) {
        self.segments = segments
        self.transform = transform
        self.fill = fill
        self.stroke = stroke
        self.strokeWidth = strokeWidth
        self.dashPattern = dashPattern
        self.lineCap = lineCap
        self.lineJoin = lineJoin
    }
}

/// 文字對齊點(SVG `text-anchor`)。
public enum MermaidTextAnchor: Sendable, Equatable {
    case start, middle, end
}

/// 一段同樣式的文字。
public struct MermaidTextSpan: Sendable, Equatable {
    public var text: String
    public var fontSize: Double
    public var isBold: Bool
    public var isItalic: Bool
    public var isMonospaced: Bool
    public var isUnderlined: Bool
    public var fill: MermaidPaint

    /// 建立文字片段。
    public init(
        text: String, fontSize: Double, isBold: Bool, isItalic: Bool, isMonospaced: Bool, isUnderlined: Bool,
        fill: MermaidPaint
    ) {
        self.text = text
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.isMonospaced = isMonospaced
        self.isUnderlined = isUnderlined
        self.fill = fill
    }
}

/// 一行文字:`origin` 是基線上的對齊點。
public struct MermaidTextLine: Sendable, Equatable {
    public var origin: MermaidPoint
    public var anchor: MermaidTextAnchor
    public var spans: [MermaidTextSpan]

    /// 建立一行文字。
    public init(origin: MermaidPoint, anchor: MermaidTextAnchor, spans: [MermaidTextSpan]) {
        self.origin = origin
        self.anchor = anchor
        self.spans = spans
    }
}

/// 一個 `<text>`:有座標的 `<tspan>` 另起一行，沒座標的接在同一行後面。
public struct MermaidText: Sendable, Equatable {
    public var lines: [MermaidTextLine]
    public var transform: MermaidTransform

    /// 建立文字指令。
    public init(lines: [MermaidTextLine], transform: MermaidTransform) {
        self.lines = lines
        self.transform = transform
    }
}

/// 解析失敗的原因;`requiresWebFallback` 表示改用 WebKit 快照。
public enum MermaidSVGError: Error, Sendable, Equatable {
    /// 含 `foreignObject`(例如數學標籤)，自製繪製器不畫。
    case requiresWebFallback(element: String)
    case unsupportedElement(String)
    case unsupportedPaint(String)
    case malformedPathData(String)
    case malformedMarkup(String)
    case missingSize
}
