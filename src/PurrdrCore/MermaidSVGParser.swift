import Foundation

extension MermaidDrawing {
    /// 解析 pele 輸出的 SVG 子集。
    public static func parse(svg: String) throws(MermaidSVGError) -> MermaidDrawing {
        var reader = MermaidXMLReader(source: svg)
        let root = try reader.readDocument()
        guard root.name == "svg" else { throw .unsupportedElement(root.name) }
        var converter = MermaidSVGConverter()
        return try converter.convert(root: root)
    }

    /// 只讀根元素的顯示大小(WebKit 快照用，不檢查內容)。
    static func declaredSize(svg: String) throws(MermaidSVGError) -> MermaidSize {
        var reader = MermaidXMLReader(source: svg)
        return try MermaidSVGConverter.frame(of: reader.readDocument()).size
    }
}

// MARK: - XML

struct MermaidXMLElement {
    var name: String
    var attributes: [String: String]
    var children: [MermaidXMLNode]
}

enum MermaidXMLNode {
    case element(MermaidXMLElement)
    case text(String)
}

/// 只處理 pele 會輸出的 XML:元素、屬性、文字、註解、CDATA 與基本實體。
struct MermaidXMLReader {
    private let bytes: [UInt8]
    private var index = 0

    init(source: String) {
        bytes = Array(source.utf8)
    }

    mutating func readDocument() throws(MermaidSVGError) -> MermaidXMLElement {
        try skipMisc()
        guard peek() == UInt8(ascii: "<") else { throw .malformedMarkup("找不到根元素") }
        let root = try readElement()
        try skipMisc()
        guard index == bytes.count else { throw .malformedMarkup("根元素之後還有內容") }
        return root
    }

    private func peek(_ offset: Int = 0) -> UInt8? {
        index + offset < bytes.count ? bytes[index + offset] : nil
    }

    private func hasPrefix(_ prefix: String) -> Bool {
        let prefixBytes = Array(prefix.utf8)
        guard index + prefixBytes.count <= bytes.count else { return false }
        return Array(bytes[index..<index + prefixBytes.count]) == prefixBytes
    }

    private mutating func skipWhitespace() {
        while let byte = peek(), Self.isWhitespace(byte) {
            index += 1
        }
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    /// 略過空白、`<?xml?>`、註解與 DOCTYPE。
    private mutating func skipMisc() throws(MermaidSVGError) {
        while true {
            skipWhitespace()
            if hasPrefix("<?") {
                try skip(past: "?>")
            } else if hasPrefix("<!--") {
                try skip(past: "-->")
            } else if hasPrefix("<!") && !hasPrefix("<![CDATA[") {
                try skip(past: ">")
            } else {
                return
            }
        }
    }

    private mutating func skip(past terminator: String) throws(MermaidSVGError) {
        while index < bytes.count {
            if hasPrefix(terminator) {
                index += terminator.utf8.count
                return
            }
            index += 1
        }
        throw .malformedMarkup("缺少 \(terminator)")
    }

    private mutating func readName() throws(MermaidSVGError) -> String {
        let start = index
        while let byte = peek(), !Self.isWhitespace(byte), byte != UInt8(ascii: ">"), byte != UInt8(ascii: "/"),
              byte != UInt8(ascii: "=") {
            index += 1
        }
        guard index > start else { throw .malformedMarkup("缺少名稱") }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private mutating func readElement() throws(MermaidSVGError) -> MermaidXMLElement {
        index += 1  // <
        let name = try readName()
        var attributes: [String: String] = [:]
        while true {
            skipWhitespace()
            guard let byte = peek() else { throw .malformedMarkup("<\(name)> 沒有結束") }
            if byte == UInt8(ascii: "/") {
                guard peek(1) == UInt8(ascii: ">") else { throw .malformedMarkup("<\(name)> 格式錯誤") }
                index += 2
                return MermaidXMLElement(name: name, attributes: attributes, children: [])
            }
            if byte == UInt8(ascii: ">") {
                index += 1
                break
            }
            let attributeName = try readName()
            skipWhitespace()
            guard peek() == UInt8(ascii: "=") else { throw .malformedMarkup("屬性 \(attributeName) 沒有值") }
            index += 1
            skipWhitespace()
            guard let quote = peek(), quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") else {
                throw .malformedMarkup("屬性 \(attributeName) 沒有引號")
            }
            index += 1
            let valueStart = index
            while let valueByte = peek(), valueByte != quote {
                index += 1
            }
            guard peek() == quote else { throw .malformedMarkup("屬性 \(attributeName) 沒有結束") }
            attributes[attributeName] = Self.decodeEntities(String(decoding: bytes[valueStart..<index], as: UTF8.self))
            index += 1
        }

        var children: [MermaidXMLNode] = []
        while true {
            guard index < bytes.count else { throw .malformedMarkup("<\(name)> 沒有關閉") }
            if hasPrefix("</") {
                index += 2
                let closingName = try readName()
                skipWhitespace()
                guard closingName == name, peek() == UInt8(ascii: ">") else {
                    throw .malformedMarkup("<\(name)> 與 </\(closingName)> 不成對")
                }
                index += 1
                return MermaidXMLElement(name: name, attributes: attributes, children: children)
            }
            if hasPrefix("<!--") {
                try skip(past: "-->")
            } else if hasPrefix("<![CDATA[") {
                index += 9
                let start = index
                try skip(past: "]]>")
                children.append(.text(String(decoding: bytes[start..<index - 3], as: UTF8.self)))
            } else if peek() == UInt8(ascii: "<") {
                children.append(.element(try readElement()))
            } else {
                let start = index
                while let byte = peek(), byte != UInt8(ascii: "<") {
                    index += 1
                }
                children.append(.text(Self.decodeEntities(String(decoding: bytes[start..<index], as: UTF8.self))))
            }
        }
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var decoded = ""
        var remainder = Substring(text)
        while let ampersand = remainder.firstIndex(of: "&") {
            decoded += remainder[..<ampersand]
            let afterAmpersand = remainder.index(after: ampersand)
            guard let semicolon = remainder[afterAmpersand...].firstIndex(of: ";") else {
                break
            }
            let entity = String(remainder[afterAmpersand..<semicolon])
            if let replacement = Self.entityValue(entity) {
                decoded += replacement
            } else {
                decoded += remainder[ampersand...semicolon]
            }
            remainder = remainder[remainder.index(after: semicolon)...]
        }
        decoded += remainder
        return decoded
    }

    private static func entityValue(_ entity: String) -> String? {
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        default:
            let codePoint: UInt32?
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                codePoint = UInt32(entity.dropFirst(2), radix: 16)
            } else if entity.hasPrefix("#") {
                codePoint = UInt32(entity.dropFirst())
            } else {
                codePoint = nil
            }
            guard let codePoint, let scalar = Unicode.Scalar(codePoint) else { return nil }
            return String(Character(scalar))
        }
    }
}

// MARK: - 樣式

/// 會往下繼承的呈現屬性(原始字串，用到時才展開變數)。
struct MermaidInheritedStyle {
    var customProperties: [String: String] = [:]
    var properties: [String: String] = [
        "fill": "black", "stroke": "none", "stroke-width": "1", "stroke-dasharray": "none",
        "stroke-linecap": "butt", "stroke-linejoin": "miter", "fill-opacity": "1", "stroke-opacity": "1",
        "font-size": "16", "font-weight": "normal", "font-style": "normal", "font-family": "sans-serif",
        "text-anchor": "start", "color": "black", "text-decoration": "none",
    ]
    /// `opacity` 不繼承，但群組的不透明度會乘到子元素(近似合成)。
    var opacity: Double = 1
}

/// 元素自己的屬性(不繼承):`transform` 以外由屬性或 style 宣告。
struct MermaidElementStyle {
    var inherited: MermaidInheritedStyle
    var local: [String: String]
}

struct MermaidSVGConverter {
    private static let inheritedNames: Set<String> = [
        "fill", "stroke", "stroke-width", "stroke-dasharray", "stroke-linecap", "stroke-linejoin", "fill-opacity",
        "stroke-opacity", "font-size", "font-weight", "font-style", "font-family", "text-anchor", "color",
        "text-decoration",
    ]
    private static let localNames: Set<String> = ["opacity", "rx", "ry", "display", "visibility"]
    private static let skippedElements: Set<String> = [
        "title", "desc", "defs", "metadata", "linearGradient", "radialGradient", "stop", "clipPath", "mask", "marker",
        "symbol", "pattern", "filter",
    ]
    /// 半徑 1 的四分之一圓用貝茲曲線近似時，控制點離端點的距離。
    static let circleKappa = 0.5522847498307936

    private var commands: [MermaidDrawCommand] = []

    mutating func convert(root: MermaidXMLElement) throws(MermaidSVGError) -> MermaidDrawing {
        let frame = try Self.frame(of: root)
        let rootStyle = try style(of: root, inheriting: MermaidInheritedStyle())
        try convertChildren(of: root, style: rootStyle.inherited, transform: .identity)
        return MermaidDrawing(size: frame.size, viewBox: frame.viewBox, commands: commands)
    }

    /// 根元素的顯示大小與 viewBox;只有一邊時用 viewBox 補。
    static func frame(of root: MermaidXMLElement) throws(MermaidSVGError) -> (size: MermaidSize, viewBox: MermaidRect) {
        let viewBoxNumbers = root.attributes["viewBox"].map(numberList) ?? []
        let viewBox: MermaidRect? = viewBoxNumbers.count == 4
            ? MermaidRect(x: viewBoxNumbers[0], y: viewBoxNumbers[1], width: viewBoxNumbers[2], height: viewBoxNumbers[3])
            : nil
        let width = root.attributes["width"].flatMap(length) ?? viewBox?.width
        let height = root.attributes["height"].flatMap(length) ?? viewBox?.height
        guard let width, let height else { throw .missingSize }
        return (MermaidSize(width: width, height: height), viewBox ?? MermaidRect(x: 0, y: 0, width: width, height: height))
    }

    private mutating func convertChildren(
        of element: MermaidXMLElement, style: MermaidInheritedStyle, transform: MermaidTransform
    ) throws(MermaidSVGError) {
        for child in element.children {
            guard case .element(let childElement) = child else { continue }
            try convert(element: childElement, parentStyle: style, parentTransform: transform)
        }
    }

    private mutating func convert(
        element: MermaidXMLElement, parentStyle: MermaidInheritedStyle, parentTransform: MermaidTransform
    ) throws(MermaidSVGError) {
        if element.name == "foreignObject" { throw .requiresWebFallback(element: element.name) }
        if Self.skippedElements.contains(element.name) { return }

        let elementStyle = try style(of: element, inheriting: parentStyle)
        if elementStyle.local["display"]?.trimmingCharacters(in: .whitespaces) == "none" { return }
        let transform = parentTransform.concatenating(try Self.transform(element.attributes["transform"] ?? ""))

        switch element.name {
        case "g", "a":
            try convertChildren(of: element, style: elementStyle.inherited, transform: transform)
        case "text":
            if elementStyle.local["visibility"] == "hidden" { return }
            let text = try convertText(element, style: elementStyle.inherited, transform: transform)
            if !text.lines.isEmpty {
                commands.append(.text(text))
            }
        case "path", "rect", "circle", "ellipse", "line", "polyline", "polygon":
            if elementStyle.local["visibility"] == "hidden" { return }
            let segments = try shapeSegments(element, style: elementStyle)
            guard !segments.isEmpty else { return }
            commands.append(.shape(try shape(segments: segments, style: elementStyle.inherited, transform: transform)))
        default:
            throw .unsupportedElement(element.name)
        }
    }

    /// 屬性先套，再套 style 宣告(後者優先);自訂屬性(`--x`)只來自 style。
    private func style(of element: MermaidXMLElement, inheriting parent: MermaidInheritedStyle) throws(MermaidSVGError)
        -> MermaidElementStyle {
        var inherited = parent
        var local: [String: String] = [:]
        func apply(_ name: String, _ value: String) {
            if name.hasPrefix("--") {
                inherited.customProperties[name] = value
            } else if name == "font" {
                for (fontProperty, fontValue) in Self.fontShorthand(value) {
                    inherited.properties[fontProperty] = fontValue
                }
            } else if Self.inheritedNames.contains(name) {
                inherited.properties[name] = value
            } else if Self.localNames.contains(name) {
                local[name] = value
            }
        }
        for (name, value) in element.attributes.sorted(by: { $0.key < $1.key }) {
            apply(name, value)
        }
        for (name, value) in Self.declarations(element.attributes["style"] ?? "") {
            apply(name, value)
        }
        if let opacity = local["opacity"] {
            inherited.opacity *= Self.number(resolvedLength(opacity, in: inherited)) ?? 1
        }
        return MermaidElementStyle(inherited: inherited, local: local)
    }

    // MARK: 形狀

    private func shapeSegments(_ element: MermaidXMLElement, style: MermaidElementStyle) throws(MermaidSVGError)
        -> [MermaidPathSegment] {
        let attributes = element.attributes
        func value(_ name: String) -> Double {
            attributes[name].flatMap { Self.number(resolvedLength($0, in: style.inherited)) } ?? 0
        }
        switch element.name {
        case "path":
            return try MermaidPathDataParser.segments(attributes["d"] ?? "")
        case "rect":
            let width = value("width")
            let height = value("height")
            guard width > 0, height > 0 else { return [] }
            let radiusX = (style.local["rx"] ?? attributes["rx"]).flatMap { Self.number(resolvedLength($0, in: style.inherited)) }
            let radiusY = (style.local["ry"] ?? attributes["ry"]).flatMap { Self.number(resolvedLength($0, in: style.inherited)) }
            return Self.rectSegments(
                MermaidRect(x: value("x"), y: value("y"), width: width, height: height),
                radiusX: radiusX ?? radiusY ?? 0, radiusY: radiusY ?? radiusX ?? 0
            )
        case "circle":
            let radius = value("r")
            guard radius > 0 else { return [] }
            return Self.ellipseSegments(center: MermaidPoint(value("cx"), value("cy")), radiusX: radius, radiusY: radius)
        case "ellipse":
            let radiusX = value("rx")
            let radiusY = value("ry")
            guard radiusX > 0, radiusY > 0 else { return [] }
            return Self.ellipseSegments(center: MermaidPoint(value("cx"), value("cy")), radiusX: radiusX, radiusY: radiusY)
        case "line":
            return [.move(MermaidPoint(value("x1"), value("y1"))), .line(MermaidPoint(value("x2"), value("y2")))]
        default:
            let numbers = Self.numberList(attributes["points"] ?? "")
            let points = stride(from: 0, to: numbers.count - 1, by: 2).map { MermaidPoint(numbers[$0], numbers[$0 + 1]) }
            guard let first = points.first else { return [] }
            var segments: [MermaidPathSegment] = [.move(first)]
            segments += points.dropFirst().map { .line($0) }
            if element.name == "polygon" {
                segments.append(.close)
            }
            return segments
        }
    }

    static func rectSegments(_ rect: MermaidRect, radiusX: Double, radiusY: Double) -> [MermaidPathSegment] {
        let rx = min(max(radiusX, 0), rect.width / 2)
        let ry = min(max(radiusY, 0), rect.height / 2)
        let left = rect.x
        let top = rect.y
        let right = rect.x + rect.width
        let bottom = rect.y + rect.height
        guard rx > 0, ry > 0 else {
            return [
                .move(MermaidPoint(left, top)), .line(MermaidPoint(right, top)), .line(MermaidPoint(right, bottom)),
                .line(MermaidPoint(left, bottom)), .close,
            ]
        }
        let kx = rx * circleKappa
        let ky = ry * circleKappa
        return [
            .move(MermaidPoint(left + rx, top)),
            .line(MermaidPoint(right - rx, top)),
            .cubic(control1: MermaidPoint(right - rx + kx, top), control2: MermaidPoint(right, top + ry - ky), to: MermaidPoint(right, top + ry)),
            .line(MermaidPoint(right, bottom - ry)),
            .cubic(control1: MermaidPoint(right, bottom - ry + ky), control2: MermaidPoint(right - rx + kx, bottom), to: MermaidPoint(right - rx, bottom)),
            .line(MermaidPoint(left + rx, bottom)),
            .cubic(control1: MermaidPoint(left + rx - kx, bottom), control2: MermaidPoint(left, bottom - ry + ky), to: MermaidPoint(left, bottom - ry)),
            .line(MermaidPoint(left, top + ry)),
            .cubic(control1: MermaidPoint(left, top + ry - ky), control2: MermaidPoint(left + rx - kx, top), to: MermaidPoint(left + rx, top)),
            .close,
        ]
    }

    static func ellipseSegments(center: MermaidPoint, radiusX: Double, radiusY: Double) -> [MermaidPathSegment] {
        let kx = radiusX * circleKappa
        let ky = radiusY * circleKappa
        let (cx, cy) = (center.x, center.y)
        return [
            .move(MermaidPoint(cx + radiusX, cy)),
            .cubic(control1: MermaidPoint(cx + radiusX, cy + ky), control2: MermaidPoint(cx + kx, cy + radiusY), to: MermaidPoint(cx, cy + radiusY)),
            .cubic(control1: MermaidPoint(cx - kx, cy + radiusY), control2: MermaidPoint(cx - radiusX, cy + ky), to: MermaidPoint(cx - radiusX, cy)),
            .cubic(control1: MermaidPoint(cx - radiusX, cy - ky), control2: MermaidPoint(cx - kx, cy - radiusY), to: MermaidPoint(cx, cy - radiusY)),
            .cubic(control1: MermaidPoint(cx + kx, cy - radiusY), control2: MermaidPoint(cx + radiusX, cy - ky), to: MermaidPoint(cx + radiusX, cy)),
            .close,
        ]
    }

    private func shape(segments: [MermaidPathSegment], style: MermaidInheritedStyle, transform: MermaidTransform)
        throws(MermaidSVGError) -> MermaidShape {
        let properties = style.properties
        let fillOpacity = Self.number(resolvedLength(properties["fill-opacity"] ?? "1", in: style)) ?? 1
        let strokeOpacity = Self.number(resolvedLength(properties["stroke-opacity"] ?? "1", in: style)) ?? 1
        let dashValue = resolvedLength(properties["stroke-dasharray"] ?? "none", in: style)
        let lineCap: MermaidLineCap = switch resolvedLength(properties["stroke-linecap"] ?? "", in: style) {
        case "round": .round
        case "square": .square
        default: .butt
        }
        let lineJoin: MermaidLineJoin = switch resolvedLength(properties["stroke-linejoin"] ?? "", in: style) {
        case "round": .round
        case "bevel": .bevel
        default: .miter
        }
        return MermaidShape(
            segments: segments,
            transform: transform,
            fill: try paint(properties["fill"] ?? "black", opacity: fillOpacity * style.opacity, style: style),
            stroke: try paint(properties["stroke"] ?? "none", opacity: strokeOpacity * style.opacity, style: style),
            strokeWidth: Self.number(resolvedLength(properties["stroke-width"] ?? "1", in: style)) ?? 1,
            dashPattern: dashValue == "none" ? [] : Self.numberList(dashValue),
            lineCap: lineCap,
            lineJoin: lineJoin
        )
    }

    // MARK: 文字

    private struct TextLineBuilder {
        var lines: [MermaidTextLine] = []

        mutating func startLine(at origin: MermaidPoint, anchor: MermaidTextAnchor) {
            lines.append(MermaidTextLine(origin: origin, anchor: anchor, spans: []))
        }

        mutating func append(_ span: MermaidTextSpan) {
            guard !span.text.isEmpty, !lines.isEmpty else { return }
            lines[lines.count - 1].spans.append(span)
        }

        var currentOrigin: MermaidPoint {
            lines.last?.origin ?? MermaidPoint(0, 0)
        }

        /// 行首行尾的空白不畫，空的片段與行拿掉。
        func finished() -> [MermaidTextLine] {
            lines.compactMap { line in
                var trimmed = line
                if let first = trimmed.spans.indices.first {
                    trimmed.spans[first].text = String(trimmed.spans[first].text.drop { $0 == " " })
                }
                if let last = trimmed.spans.indices.last {
                    var text = trimmed.spans[last].text
                    while text.last == " " {
                        text.removeLast()
                    }
                    trimmed.spans[last].text = text
                }
                trimmed.spans.removeAll { $0.text.isEmpty }
                return trimmed.spans.isEmpty ? nil : trimmed
            }
        }
    }

    private func convertText(_ element: MermaidXMLElement, style: MermaidInheritedStyle, transform: MermaidTransform)
        throws(MermaidSVGError) -> MermaidText {
        var builder = TextLineBuilder()
        let preservesSpace = element.attributes["xml:space"] == "preserve"
        builder.startLine(
            at: MermaidPoint(firstNumber(element.attributes["x"]) ?? 0, firstNumber(element.attributes["y"]) ?? 0),
            anchor: anchor(style)
        )
        try appendTextContent(of: element, style: style, preservesSpace: preservesSpace, into: &builder)
        return MermaidText(lines: builder.finished(), transform: transform)
    }

    private func appendTextContent(
        of element: MermaidXMLElement, style: MermaidInheritedStyle, preservesSpace: Bool, into builder: inout TextLineBuilder
    ) throws(MermaidSVGError) {
        for child in element.children {
            switch child {
            case .text(let content):
                builder.append(try span(content, style: style, preservesSpace: preservesSpace))
            case .element(let childElement):
                if Self.skippedElements.contains(childElement.name) { continue }
                guard childElement.name == "tspan" || childElement.name == "a" else {
                    if childElement.name == "foreignObject" { throw .requiresWebFallback(element: childElement.name) }
                    throw .unsupportedElement(childElement.name)
                }
                let childStyle = try self.style(of: childElement, inheriting: style).inherited
                let attributes = childElement.attributes
                let explicitX = firstNumber(attributes["x"])
                let explicitY = firstNumber(attributes["y"])
                let shiftY = firstNumber(attributes["dy"])
                if explicitX != nil || explicitY != nil || shiftY != nil {
                    let origin = builder.currentOrigin
                    builder.startLine(
                        at: MermaidPoint(explicitX ?? origin.x, (explicitY ?? origin.y) + (shiftY ?? 0)),
                        anchor: anchor(childStyle)
                    )
                }
                try appendTextContent(of: childElement, style: childStyle, preservesSpace: preservesSpace, into: &builder)
            }
        }
    }

    private func span(_ content: String, style: MermaidInheritedStyle, preservesSpace: Bool) throws(MermaidSVGError)
        -> MermaidTextSpan {
        let properties = style.properties
        var text = content
        if !preservesSpace {
            text = text.replacingOccurrences(of: "[\\t\\r\\n ]+", with: " ", options: .regularExpression)
        }
        let weight = resolvedLength(properties["font-weight"] ?? "normal", in: style).lowercased()
        let fontStyle = resolvedLength(properties["font-style"] ?? "normal", in: style).lowercased()
        let family = expand(properties["font-family"] ?? "", in: style).lowercased()
        let fillOpacity = Self.number(resolvedLength(properties["fill-opacity"] ?? "1", in: style)) ?? 1
        return MermaidTextSpan(
            text: text,
            fontSize: Self.number(resolvedLength(properties["font-size"] ?? "16", in: style)) ?? 16,
            isBold: weight == "bold" || weight == "bolder" || (Double(weight) ?? 0) >= 600,
            isItalic: fontStyle == "italic" || fontStyle == "oblique",
            isMonospaced: family.contains("mono"),
            isUnderlined: resolvedLength(properties["text-decoration"] ?? "", in: style).contains("underline"),
            fill: try paint(properties["fill"] ?? "black", opacity: fillOpacity * style.opacity, style: style)
        )
    }

    private func anchor(_ style: MermaidInheritedStyle) -> MermaidTextAnchor {
        switch resolvedLength(style.properties["text-anchor"] ?? "start", in: style) {
        case "middle": .middle
        case "end": .end
        default: .start
        }
    }

    private func firstNumber(_ value: String?) -> Double? {
        value.flatMap { Self.numberList($0).first }
    }

    // MARK: 變數與顏色

    /// 展開 app 不認得的私有變數(如 `--_l`);主題色票(`--pele-*`)保留給色票代換。
    func expand(_ value: String, in style: MermaidInheritedStyle, depth: Int = 0) -> String {
        guard depth < 16, let varRange = value.range(of: "var(") else { return value }
        guard let closing = Self.matchingParenthesis(in: value, openingAt: value.index(before: varRange.upperBound)) else {
            return value
        }
        let inner = String(value[varRange.upperBound..<closing])
        let (name, fallback) = Self.splitFirstArgument(inner)
        let replacement: String
        if let defined = style.customProperties[name] {
            replacement = expand(defined, in: style, depth: depth + 1)
        } else if name.hasPrefix("--pele-") {
            let expandedFallback = fallback.map { expand($0, in: style, depth: depth + 1) }
            replacement = "\u{1}\(name)\(expandedFallback.map { ",\($0)" } ?? "")\u{2}"
        } else {
            replacement = fallback.map { expand($0, in: style, depth: depth + 1) } ?? ""
        }
        let rest = String(value[value.index(after: closing)...])
        let expanded = String(value[..<varRange.lowerBound]) + replacement + expand(rest, in: style, depth: depth + 1)
        return depth == 0 ? Self.restoreTokenMarkers(expanded) : expanded
    }

    private static func restoreTokenMarkers(_ value: String) -> String {
        value.replacingOccurrences(of: "\u{1}", with: "var(").replacingOccurrences(of: "\u{2}", with: ")")
    }

    /// 長度、粗細等非顏色的值：主題變數一律用 pele 的預設值。
    func resolvedLength(_ value: String, in style: MermaidInheritedStyle) -> String {
        var resolved = expand(value, in: style)
        while let varRange = resolved.range(of: "var(") {
            guard let closing = Self.matchingParenthesis(in: resolved, openingAt: resolved.index(before: varRange.upperBound)) else {
                break
            }
            let (_, fallback) = Self.splitFirstArgument(String(resolved[varRange.upperBound..<closing]))
            resolved.replaceSubrange(varRange.lowerBound...closing, with: fallback ?? "")
        }
        return resolved.trimmingCharacters(in: .whitespaces)
    }

    private func paint(_ value: String, opacity: Double, style: MermaidInheritedStyle) throws(MermaidSVGError) -> MermaidPaint {
        guard let color = try color(expand(value, in: style), style: style, depth: 0) else { return .none }
        return .color(color, opacity: opacity)
    }

    /// `nil` 表示不畫(`none`、`transparent`)。
    private func color(_ rawValue: String, style: MermaidInheritedStyle, depth: Int) throws(MermaidSVGError) -> MermaidColor? {
        let value = rawValue.trimmingCharacters(in: .whitespaces)
        let lowered = value.lowercased()
        if lowered == "none" || lowered == "transparent" { return nil }
        if lowered == "currentcolor" {
            guard depth < 4 else { return .rgba(MermaidRGBA(red: 0, green: 0, blue: 0)) }
            return try color(expand(style.properties["color"] ?? "black", in: style), style: style, depth: depth + 1)
        }
        if lowered.hasPrefix("var("), let closing = Self.matchingParenthesis(in: value, openingAt: value.index(value.startIndex, offsetBy: 3)),
           value.index(after: closing) == value.endIndex {
            let (name, fallback) = Self.splitFirstArgument(String(value[value.index(value.startIndex, offsetBy: 4)..<closing]))
            var fallbackColor: MermaidColor?
            if let fallback {
                fallbackColor = try color(fallback, style: style, depth: depth + 1)
            }
            return .token(String(name.dropFirst("--pele-".count)), fallback: fallbackColor)
        }
        if lowered.hasPrefix("color-mix(") && lowered.hasSuffix(")") {
            return try colorMix(String(value.dropFirst("color-mix(".count).dropLast()), original: value, style: style, depth: depth)
        }
        if let literal = Self.literalColor(lowered) {
            return .rgba(literal)
        }
        throw .unsupportedPaint(value)
    }

    private func colorMix(_ arguments: String, original: String, style: MermaidInheritedStyle, depth: Int) throws(MermaidSVGError)
        -> MermaidColor {
        let parts = Self.splitTopLevel(arguments, separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3, parts[0].lowercased() == "in srgb" else { throw .unsupportedPaint(original) }
        func colorAndWeight(_ part: String) throws(MermaidSVGError) -> (MermaidColor, Double?) {
            var colorPart = part
            var weight: Double?
            if let lastSpace = part.lastIndex(of: " "), part.hasSuffix("%"),
               let percent = Double(part[part.index(after: lastSpace)...].dropLast()) {
                weight = percent / 100
                colorPart = String(part[..<lastSpace])
            }
            guard let mixed = try color(colorPart, style: style, depth: depth + 1) else { throw .unsupportedPaint(original) }
            return (mixed, weight)
        }
        let (first, firstWeight) = try colorAndWeight(parts[1])
        let (second, secondWeight) = try colorAndWeight(parts[2])
        let weight = firstWeight ?? secondWeight.map { 1 - $0 } ?? 0.5
        return .mix(first, firstWeight: weight, second)
    }

    private static let namedColors: [String: UInt32] = [
        "black": 0x000000, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF,
        "yellow": 0xFFFF00, "orange": 0xFFA500, "purple": 0x800080, "gray": 0x808080, "grey": 0x808080,
        "pink": 0xFFC0CB, "cyan": 0x00FFFF, "aqua": 0x00FFFF, "magenta": 0xFF00FF, "fuchsia": 0xFF00FF,
        "lime": 0x00FF00, "navy": 0x000080, "teal": 0x008080, "maroon": 0x800000, "olive": 0x808000,
        "silver": 0xC0C0C0, "brown": 0xA52A2A, "gold": 0xFFD700, "lightgray": 0xD3D3D3, "lightgrey": 0xD3D3D3,
        "darkgray": 0xA9A9A9, "darkgrey": 0xA9A9A9, "lightblue": 0xADD8E6, "lightgreen": 0x90EE90,
    ]

    static func literalColor(_ value: String) -> MermaidRGBA? {
        if value.hasPrefix("#") {
            let digits = Array(value.dropFirst())
            let expanded: [Character]
            switch digits.count {
            case 3, 4: expanded = digits.flatMap { [$0, $0] }
            case 6, 8: expanded = digits
            default: return nil
            }
            guard let packed = UInt64(String(expanded), radix: 16) else { return nil }
            if expanded.count == 8 {
                return MermaidRGBA(hex: UInt32(packed >> 8), alpha: Double(packed & 0xFF) / 255)
            }
            return MermaidRGBA(hex: UInt32(packed))
        }
        if value.hasPrefix("rgb(") || value.hasPrefix("rgba("), value.hasSuffix(")"),
           let open = value.firstIndex(of: "(") {
            let channels = value[value.index(after: open)..<value.index(before: value.endIndex)]
                .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
                .map { String($0) }
            guard channels.count == 3 || channels.count == 4 else { return nil }
            func channel(_ text: String, scale: Double) -> Double? {
                if text.hasSuffix("%") { return Double(text.dropLast()).map { $0 / 100 } }
                return Double(text).map { $0 / scale }
            }
            guard let red = channel(channels[0], scale: 255), let green = channel(channels[1], scale: 255),
                  let blue = channel(channels[2], scale: 255) else { return nil }
            let alpha = channels.count == 4 ? channel(channels[3], scale: 1) : 1
            guard let alpha else { return nil }
            return MermaidRGBA(red: red, green: green, blue: blue, alpha: alpha)
        }
        return namedColors[value].map { MermaidRGBA(hex: $0) }
    }

    // MARK: 字串工具

    /// `name, fallback` 拆成名稱與預設值(預設值裡可以再有逗號)。
    static func splitFirstArgument(_ inner: String) -> (String, String?) {
        guard let comma = inner.firstIndex(of: ",") else {
            return (inner.trimmingCharacters(in: .whitespaces), nil)
        }
        return (
            inner[..<comma].trimmingCharacters(in: .whitespaces),
            inner[inner.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        )
    }

    static func matchingParenthesis(in value: String, openingAt opening: String.Index) -> String.Index? {
        var depth = 0
        var cursor = opening
        while cursor < value.endIndex {
            if value[cursor] == "(" {
                depth += 1
            } else if value[cursor] == ")" {
                depth -= 1
                if depth == 0 { return cursor }
            }
            cursor = value.index(after: cursor)
        }
        return nil
    }

    static func splitTopLevel(_ value: String, separator: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in value {
            if character == "(" {
                depth += 1
            } else if character == ")" {
                depth -= 1
            }
            if character == separator && depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        return parts
    }

    static func declarations(_ style: String) -> [(String, String)] {
        splitTopLevel(style, separator: ";").compactMap { declaration in
            guard let colon = declaration.firstIndex(of: ":") else { return nil }
            let name = declaration[..<colon].trimmingCharacters(in: .whitespaces)
            let value = declaration[declaration.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : (name, value)
        }
    }

    /// `font: bold italic 14px sans-serif` 只取大小、粗細、斜體;字型一律用系統字。
    static func fontShorthand(_ value: String) -> [(String, String)] {
        var result: [(String, String)] = []
        for word in value.split(separator: " ").map({ $0.lowercased() }) {
            if word.hasSuffix("px"), let size = Double(word.dropLast(2)) {
                result.append(("font-size", String(size)))
            } else if word == "bold" || word == "bolder" || (Int(word) ?? 0) >= 100 {
                result.append(("font-weight", word))
            } else if word == "italic" || word == "oblique" {
                result.append(("font-style", word))
            }
        }
        return result
    }

    static func number(_ value: String) -> Double? {
        var trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("px") {
            trimmed.removeLast(2)
        }
        return Double(trimmed)
    }

    static func length(_ value: String) -> Double? {
        number(value)
    }

    static func numberList(_ value: String) -> [Double] {
        value.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" || $0 == "\t" }).compactMap { number(String($0)) }
    }

    static func transform(_ value: String) throws(MermaidSVGError) -> MermaidTransform {
        var result = MermaidTransform.identity
        var remainder = Substring(value)
        while let open = remainder.firstIndex(of: "("), let close = remainder[open...].firstIndex(of: ")") {
            let name = remainder[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " ,\n\t"))
            let arguments = numberList(String(remainder[remainder.index(after: open)..<close]))
            let step: MermaidTransform
            switch (name, arguments.count) {
            case ("translate", 1): step = .translation(arguments[0], 0)
            case ("translate", 2): step = .translation(arguments[0], arguments[1])
            case ("rotate", 1): step = .rotation(degrees: arguments[0])
            case ("rotate", 3):
                step = MermaidTransform.translation(arguments[1], arguments[2])
                    .concatenating(.rotation(degrees: arguments[0]))
                    .concatenating(.translation(-arguments[1], -arguments[2]))
            case ("scale", 1): step = .scale(arguments[0], arguments[0])
            case ("scale", 2): step = .scale(arguments[0], arguments[1])
            case ("matrix", 6):
                step = MermaidTransform(
                    a: arguments[0], b: arguments[1], c: arguments[2], d: arguments[3], tx: arguments[4], ty: arguments[5]
                )
            case ("skewX", 1): step = MermaidTransform(a: 1, b: 0, c: tan(arguments[0] * .pi / 180), d: 1, tx: 0, ty: 0)
            case ("skewY", 1): step = MermaidTransform(a: 1, b: tan(arguments[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
            default: throw .malformedMarkup("無法解析的 transform:\(value)")
            }
            result = result.concatenating(step)
            remainder = remainder[remainder.index(after: close)...]
        }
        return result
    }
}

// MARK: - 路徑資料

/// SVG path data → 絕對座標片段;弧線轉成貝茲曲線。
struct MermaidPathDataParser {
    private let bytes: [UInt8]
    private var index = 0

    private init(_ data: String) {
        bytes = Array(data.utf8)
    }

    static func segments(_ data: String) throws(MermaidSVGError) -> [MermaidPathSegment] {
        var parser = MermaidPathDataParser(data)
        guard let segments = parser.parse() else { throw .malformedPathData(data) }
        return segments
    }

    private func peek() -> UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private mutating func skipSeparators() {
        while let byte = peek(), byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == UInt8(ascii: ",") {
            index += 1
        }
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }

    private mutating func number() -> Double? {
        skipSeparators()
        let start = index
        if let sign = peek(), sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") {
            index += 1
        }
        var digitCount = 0
        while let byte = peek(), Self.isDigit(byte) {
            index += 1
            digitCount += 1
        }
        if peek() == UInt8(ascii: ".") {
            index += 1
            while let byte = peek(), Self.isDigit(byte) {
                index += 1
                digitCount += 1
            }
        }
        guard digitCount > 0 else {
            index = start
            return nil
        }
        if let exponent = peek(), exponent == UInt8(ascii: "e") || exponent == UInt8(ascii: "E") {
            let exponentStart = index
            index += 1
            if let sign = peek(), sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") {
                index += 1
            }
            var exponentDigits = 0
            while let byte = peek(), Self.isDigit(byte) {
                index += 1
                exponentDigits += 1
            }
            if exponentDigits == 0 {
                index = exponentStart
            }
        }
        return Double(String(decoding: bytes[start..<index], as: UTF8.self))
    }

    private mutating func flag() -> Bool? {
        skipSeparators()
        guard let byte = peek(), byte == UInt8(ascii: "0") || byte == UInt8(ascii: "1") else { return nil }
        index += 1
        return byte == UInt8(ascii: "1")
    }

    private mutating func point(relativeTo origin: MermaidPoint?) -> MermaidPoint? {
        guard let x = number(), let y = number() else { return nil }
        guard let origin else { return MermaidPoint(x, y) }
        return MermaidPoint(origin.x + x, origin.y + y)
    }

    private mutating func parse() -> [MermaidPathSegment]? {
        var segments: [MermaidPathSegment] = []
        var current = MermaidPoint(0, 0)
        var subpathStart = current
        var lastCubicControl: MermaidPoint?
        var lastQuadControl: MermaidPoint?
        var command: UInt8?

        while true {
            skipSeparators()
            guard let byte = peek() else { break }
            if (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z")) || (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z")) {
                command = byte
                index += 1
            } else if command == nil {
                return nil
            }
            guard let activeCommand = command else { return nil }
            let isRelative = activeCommand >= UInt8(ascii: "a")
            let origin: MermaidPoint? = isRelative ? current : nil
            var nextCubicControl: MermaidPoint?
            var nextQuadControl: MermaidPoint?

            switch activeCommand | 0x20 {
            case UInt8(ascii: "m"):
                guard let target = point(relativeTo: origin) else { return nil }
                segments.append(.move(target))
                current = target
                subpathStart = target
                command = isRelative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "z"):
                segments.append(.close)
                current = subpathStart
                command = nil
            case UInt8(ascii: "l"):
                guard let target = point(relativeTo: origin) else { return nil }
                segments.append(.line(target))
                current = target
            case UInt8(ascii: "h"):
                guard let x = number() else { return nil }
                current = MermaidPoint(isRelative ? current.x + x : x, current.y)
                segments.append(.line(current))
            case UInt8(ascii: "v"):
                guard let y = number() else { return nil }
                current = MermaidPoint(current.x, isRelative ? current.y + y : y)
                segments.append(.line(current))
            case UInt8(ascii: "c"):
                guard let control1 = point(relativeTo: origin), let control2 = point(relativeTo: origin),
                      let target = point(relativeTo: origin) else { return nil }
                segments.append(.cubic(control1: control1, control2: control2, to: target))
                current = target
                nextCubicControl = control2
            case UInt8(ascii: "s"):
                let control1 = lastCubicControl.map { MermaidPoint(2 * current.x - $0.x, 2 * current.y - $0.y) } ?? current
                guard let control2 = point(relativeTo: origin), let target = point(relativeTo: origin) else { return nil }
                segments.append(.cubic(control1: control1, control2: control2, to: target))
                current = target
                nextCubicControl = control2
            case UInt8(ascii: "q"):
                guard let control = point(relativeTo: origin), let target = point(relativeTo: origin) else { return nil }
                segments.append(.quad(control: control, to: target))
                current = target
                nextQuadControl = control
            case UInt8(ascii: "t"):
                let control = lastQuadControl.map { MermaidPoint(2 * current.x - $0.x, 2 * current.y - $0.y) } ?? current
                guard let target = point(relativeTo: origin) else { return nil }
                segments.append(.quad(control: control, to: target))
                current = target
                nextQuadControl = control
            case UInt8(ascii: "a"):
                guard let radiusX = number(), let radiusY = number(), let rotation = number(),
                      let largeArc = flag(), let sweep = flag(), let target = point(relativeTo: origin) else { return nil }
                segments += Self.arcSegments(
                    from: current, radiusX: radiusX, radiusY: radiusY, rotationDegrees: rotation,
                    largeArc: largeArc, sweep: sweep, to: target
                )
                current = target
            default:
                return nil
            }
            lastCubicControl = nextCubicControl
            lastQuadControl = nextQuadControl
        }
        return segments
    }

    /// SVG 1.1 附錄 F.6.5 的端點→圓心轉換，再把弧每段不超過 90° 換成貝茲曲線。
    static func arcSegments(
        from start: MermaidPoint, radiusX: Double, radiusY: Double, rotationDegrees: Double,
        largeArc: Bool, sweep: Bool, to end: MermaidPoint
    ) -> [MermaidPathSegment] {
        if start == end { return [] }
        var rx = abs(radiusX)
        var ry = abs(radiusY)
        guard rx > 0, ry > 0 else { return [.line(end)] }

        let phi = rotationDegrees * .pi / 180
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let halfDx = (start.x - end.x) / 2
        let halfDy = (start.y - end.y) / 2
        let primeX = cosPhi * halfDx + sinPhi * halfDy
        let primeY = -sinPhi * halfDx + cosPhi * halfDy

        let radiiScale = (primeX * primeX) / (rx * rx) + (primeY * primeY) / (ry * ry)
        if radiiScale > 1 {
            rx *= radiiScale.squareRoot()
            ry *= radiiScale.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * primeY * primeY - ry * ry * primeX * primeX
        let denominator = rx * rx * primeY * primeY + ry * ry * primeX * primeX
        let coefficient = (max(0, numerator / denominator)).squareRoot() * (largeArc == sweep ? -1 : 1)
        let centerPrimeX = coefficient * rx * primeY / ry
        let centerPrimeY = coefficient * -ry * primeX / rx
        let centerX = cosPhi * centerPrimeX - sinPhi * centerPrimeY + (start.x + end.x) / 2
        let centerY = sinPhi * centerPrimeX + cosPhi * centerPrimeY + (start.y + end.y) / 2

        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let startVectorX = (primeX - centerPrimeX) / rx
        let startVectorY = (primeY - centerPrimeY) / ry
        let endVectorX = (-primeX - centerPrimeX) / rx
        let endVectorY = (-primeY - centerPrimeY) / ry
        let startAngle = angle(1, 0, startVectorX, startVectorY)
        var sweepAngle = angle(startVectorX, startVectorY, endVectorX, endVectorY)
        if !sweep && sweepAngle > 0 {
            sweepAngle -= 2 * .pi
        } else if sweep && sweepAngle < 0 {
            sweepAngle += 2 * .pi
        }

        let pieceCount = max(1, Int((abs(sweepAngle) / (.pi / 2) - 1e-9).rounded(.up)))
        let pieceAngle = sweepAngle / Double(pieceCount)
        let handle = 4.0 / 3.0 * tan(pieceAngle / 4)
        func ellipsePoint(_ unitX: Double, _ unitY: Double) -> MermaidPoint {
            MermaidPoint(
                centerX + rx * cosPhi * unitX - ry * sinPhi * unitY,
                centerY + rx * sinPhi * unitX + ry * cosPhi * unitY
            )
        }
        return (0..<pieceCount).map { piece in
            let fromAngle = startAngle + Double(piece) * pieceAngle
            let toAngle = fromAngle + pieceAngle
            let control1 = ellipsePoint(cos(fromAngle) - handle * sin(fromAngle), sin(fromAngle) + handle * cos(fromAngle))
            let control2 = ellipsePoint(cos(toAngle) + handle * sin(toAngle), sin(toAngle) - handle * cos(toAngle))
            let pieceEnd = piece == pieceCount - 1 ? end : ellipsePoint(cos(toAngle), sin(toAngle))
            return .cubic(control1: control1, control2: control2, to: pieceEnd)
        }
    }
}
