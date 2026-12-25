import Foundation
import PurrdrCore
import Testing

/// pele 的 SVG 子集解析成繪製指令(#771)。
@Suite("Mermaid SVG 解析")
struct MermaidSVGParserTests {
    /// pele 1.13.0 對 `flowchart LR; A[手機 App] -->|HTTPS| B(主機服務)` 的實際輸出(節錄)。
    static let flowchartSample = """
    <svg xmlns="http://www.w3.org/2000/svg" class="pele pele-flowchart" viewBox="0 0 476 82" width="476" height="82" \
    style="max-width:100%;height:auto;--_bg:var(--pele-bg,#fff);--_fg:var(--pele-fg,#1f1f1f);--_l:var(--pele-line,#1f1f1f);\
    --_s:var(--pele-surface,#f3f3f3);--_b:var(--pele-border,#8a8a8a);color:var(--_fg);--_r:var(--pele-radius,4px);\
    font:16px sans-serif;font-family:var(--pele-font,sans-serif)" fill="var(--_fg)" role="graphics-document document">\
    <g class="pele-edges" fill="none" stroke="var(--_l)" stroke-linecap="round"><g class="pele-edge" data-id="L_A_B_0">\
    <path d="M108.91,40.67L207.8,40.67"/>\
    <path class="pele-marker" d="M214.8,40.67L206.8,44.03L206.8,37.31Z" fill="var(--_l)" stroke="none"/></g></g>\
    <g class="pele-edge-labels" font-size="14"><g class="pele-edge-label" data-id="L_A_B_0">\
    <text x="158.36" y="45.57" text-anchor="middle">HTTPS</text></g></g>\
    <g class="pele-nodes"><g class="pele-node pele-shape-rect" data-id="A" transform="translate(58.46,40.67)">\
    <rect x="-50.46" y="-24" width="100.91" height="48" fill="var(--_s)" stroke="var(--_b)" style="rx:var(--_r)"/>\
    <text class="pele-label" x="0" y="5.6" text-anchor="middle">手機 App</text></g></g></svg>
    """

    static let line = MermaidColor.token("line", fallback: .rgba(MermaidRGBA(hex: 0x1F1F1F)))
    static let foreground = MermaidColor.token("fg", fallback: .rgba(MermaidRGBA(hex: 0x1F1F1F)))

    static func svg(_ body: String, rootStyle: String = "") -> String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="100" height="100" \
        style="--_fg:var(--pele-fg,#1f1f1f);--_l:var(--pele-line,#1f1f1f);font:16px sans-serif;\(rootStyle)" \
        fill="var(--_fg)">\(body)</svg>
        """
    }

    static func shapes(_ drawing: MermaidDrawing) -> [MermaidShape] {
        drawing.commands.compactMap { command in
            if case .shape(let shape) = command { return shape }
            return nil
        }
    }

    static func texts(_ drawing: MermaidDrawing) -> [MermaidText] {
        drawing.commands.compactMap { command in
            if case .text(let text) = command { return text }
            return nil
        }
    }

    static func segments(_ pathData: String) throws -> [MermaidPathSegment] {
        let drawing = try MermaidDrawing.parse(svg: svg("<path d=\"\(pathData)\"/>"))
        return shapes(drawing).first?.segments ?? []
    }

    static func isClose(_ lhs: MermaidPoint, _ rhs: MermaidPoint, tolerance: Double = 0.001) -> Bool {
        abs(lhs.x - rhs.x) <= tolerance && abs(lhs.y - rhs.y) <= tolerance
    }

    static func endPoint(_ segment: MermaidPathSegment) -> MermaidPoint? {
        switch segment {
        case .move(let point), .line(let point): point
        case .quad(_, let point), .cubic(_, _, let point): point
        case .close: nil
        }
    }

    // MARK: - 整張圖

    @Test("pele 的流程圖：大小、邊線、箭頭、節點與標籤依文件順序成為繪製指令")
    func parsesPeleFlowchart() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.flowchartSample)

        #expect(drawing.size == MermaidSize(width: 476, height: 82))
        #expect(drawing.viewBox == MermaidRect(x: 0, y: 0, width: 476, height: 82))
        try #require(drawing.commands.count == 5)

        let shapes = Self.shapes(drawing)
        try #require(shapes.count == 3)
        let edge = try #require(shapes.first)
        #expect(edge.segments == [.move(MermaidPoint(108.91, 40.67)), .line(MermaidPoint(207.8, 40.67))])
        #expect(edge.fill == .none)
        #expect(edge.stroke == .color(Self.line, opacity: 1))
        #expect(edge.lineCap == .round)
        #expect(edge.strokeWidth == 1)
        #expect(edge.transform == .identity)

        let marker = try shapes.element(at: 1)
        #expect(marker.segments == [
            .move(MermaidPoint(214.8, 40.67)), .line(MermaidPoint(206.8, 44.03)), .line(MermaidPoint(206.8, 37.31)), .close,
        ])
        #expect(marker.fill == .color(Self.line, opacity: 1))
        #expect(marker.stroke == .none)

        let node = try shapes.element(at: 2)
        #expect(node.transform == .translation(58.46, 40.67))
        #expect(node.fill == .color(.token("surface", fallback: .rgba(MermaidRGBA(hex: 0xF3F3F3))), opacity: 1))
        #expect(node.stroke == .color(.token("border", fallback: .rgba(MermaidRGBA(hex: 0x8A8A8A))), opacity: 1))
        // style 的 rx:var(--_r) 經 --pele-radius 的預設值 4px 成為圓角。
        #expect(Self.isClose(try #require(node.segments.first.flatMap(Self.endPoint)), MermaidPoint(-46.46, -24)))
        #expect(node.segments.count == 10)

        let texts = Self.texts(drawing)
        try #require(texts.count == 2)
        #expect(try texts.element(at: 0).lines == [MermaidTextLine(
            origin: MermaidPoint(158.36, 45.57), anchor: .middle,
            spans: [MermaidTextSpan(
                text: "HTTPS", fontSize: 14, isBold: false, isItalic: false, isMonospaced: false, isUnderlined: false,
                fill: .color(Self.foreground, opacity: 1)
            )]
        )])
        #expect(try texts.element(at: 1).transform == .translation(58.46, 40.67))
        #expect(try texts.element(at: 1).lines.first?.spans.first?.text == "手機 App")
        #expect(try texts.element(at: 1).lines.first?.spans.first?.fontSize == 16)
    }

    @Test("只有 viewBox 時以 viewBox 當大小;都沒有就是無法解析")
    func sizeFallsBackToViewBox() throws {
        let drawing = try MermaidDrawing.parse(svg: "<svg viewBox=\"10 20 300 150\"></svg>")
        #expect(drawing.size == MermaidSize(width: 300, height: 150))
        #expect(drawing.viewBox == MermaidRect(x: 10, y: 20, width: 300, height: 150))

        #expect(throws: MermaidSVGError.missingSize) {
            try MermaidDrawing.parse(svg: "<svg></svg>")
        }
    }

    // MARK: - 路徑資料

    @Test("相對座標、H/V、M 後面接的隱含直線、Z 回到子路徑起點")
    func parsesLinesAndRelativeCommands() throws {
        let segments = try Self.segments("M10 20 l5 5 h10 v-5 H0 V0 z m1,1 L2 2 3 3")
        #expect(segments == [
            .move(MermaidPoint(10, 20)), .line(MermaidPoint(15, 25)), .line(MermaidPoint(25, 25)),
            .line(MermaidPoint(25, 20)), .line(MermaidPoint(0, 20)), .line(MermaidPoint(0, 0)), .close,
            .move(MermaidPoint(11, 21)), .line(MermaidPoint(2, 2)), .line(MermaidPoint(3, 3)),
        ])

        #expect(try Self.segments("m1 1 2 2") == [.move(MermaidPoint(1, 1)), .line(MermaidPoint(3, 3))])
    }

    @Test("數字可以緊接：.5.5、負號當分隔、科學記號")
    func parsesCompactNumbers() throws {
        #expect(try Self.segments("M.5.5L-1e1-2") == [.move(MermaidPoint(0.5, 0.5)), .line(MermaidPoint(-10, -2))])
    }

    @Test("C/S/Q/T:S 與 T 的控制點是前一段控制點的鏡射")
    func parsesCurves() throws {
        #expect(try Self.segments("M0 0C1 2 3 4 5 6S9 10 11 12") == [
            .move(MermaidPoint(0, 0)),
            .cubic(control1: MermaidPoint(1, 2), control2: MermaidPoint(3, 4), to: MermaidPoint(5, 6)),
            .cubic(control1: MermaidPoint(7, 8), control2: MermaidPoint(9, 10), to: MermaidPoint(11, 12)),
        ])
        #expect(try Self.segments("M0 0Q5 5 10 0T20 0") == [
            .move(MermaidPoint(0, 0)),
            .quad(control: MermaidPoint(5, 5), to: MermaidPoint(10, 0)),
            .quad(control: MermaidPoint(15, -5), to: MermaidPoint(20, 0)),
        ])
        #expect(try Self.segments("M10 10c1 1 2 2 3 3") == [
            .move(MermaidPoint(10, 10)),
            .cubic(control1: MermaidPoint(11, 11), control2: MermaidPoint(12, 12), to: MermaidPoint(13, 13)),
        ])
    }

    @Test("四分之一圓弧轉成一段標準的貝茲曲線(控制點距離 0.5523 半徑)")
    func convertsQuarterArcToCubic() throws {
        let segments = try Self.segments("M100 0 A100 100 0 0 1 0 100")
        try #require(segments.count == 2)
        guard case .cubic(let control1, let control2, let end) = try segments.element(at: 1) else {
            try Issue.record("不是貝茲曲線:\(segments.element(at: 1))")
            return
        }
        #expect(Self.isClose(control1, MermaidPoint(100, 55.2285)))
        #expect(Self.isClose(control2, MermaidPoint(55.2285, 100)))
        #expect(Self.isClose(end, MermaidPoint(0, 100)))
    }

    @Test("圓餅圖的大弧(216°)依 sweep 方向經過右側，拆成三段，每段終點都在圓上")
    func convertsLargePieArc() throws {
        let segments = try Self.segments("M0,0L0,-120A120,120 0 1 1 -70.53,97.08Z")
        let arcSegments = segments.dropFirst(2).dropLast()
        try #require(arcSegments.count == 3)
        for segment in arcSegments {
            guard case .cubic(_, _, let end) = segment else {
                Issue.record("不是貝茲曲線:\(segment)")
                continue
            }
            #expect(abs((end.x * end.x + end.y * end.y).squareRoot() - 120) < 0.05)
        }
        #expect(arcSegments.contains { (Self.endPoint($0)?.x ?? 0) > 100 })
        let arcEnd = try #require(arcSegments.last.flatMap(Self.endPoint))
        #expect(Self.isClose(arcEnd, MermaidPoint(-70.53, 97.08)))
        #expect(segments.last == .close)
    }

    @Test("路徑資料壞掉就回報原因")
    func rejectsMalformedPathData() {
        #expect(throws: MermaidSVGError.malformedPathData("M10")) {
            try Self.segments("M10")
        }
        #expect(throws: MermaidSVGError.malformedPathData("X5 5")) {
            try Self.segments("X5 5")
        }
    }

    // MARK: - 基本形狀

    @Test("rect、圓角 rect、circle、polygon、line 都轉成路徑")
    func convertsBasicShapesToPaths() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg("""
        <rect x="1" y="2" width="10" height="20"/>\
        <rect x="280" y="149" width="12" height="12" rx="2"/>\
        <circle cx="10" cy="10" r="10"/>\
        <polygon points="0,-32.67 52.27,0 0,32.67 -52.27,0"/>\
        <line x1="1" y1="2" x2="3" y2="4"/>
        """))
        let shapes = Self.shapes(drawing)
        try #require(shapes.count == 5)

        #expect(try shapes.element(at: 0).segments == [
            .move(MermaidPoint(1, 2)), .line(MermaidPoint(11, 2)), .line(MermaidPoint(11, 22)),
            .line(MermaidPoint(1, 22)), .close,
        ])

        let rounded = try shapes.element(at: 1).segments
        try #require(rounded.count == 10)
        #expect(try rounded.element(at: 0) == .move(MermaidPoint(282, 149)))
        #expect(try rounded.element(at: 1) == .line(MermaidPoint(290, 149)))
        #expect(Self.isClose(try #require(try Self.endPoint(rounded.element(at: 2))), MermaidPoint(292, 151)))

        let circle = try shapes.element(at: 2).segments
        try #require(circle.count == 6)
        #expect(try circle.element(at: 0) == .move(MermaidPoint(20, 10)))
        guard case .cubic(let control1, let control2, let end) = try circle.element(at: 1) else {
            try Issue.record("不是貝茲曲線:\(circle.element(at: 1))")
            return
        }
        #expect(Self.isClose(control1, MermaidPoint(20, 15.5228)))
        #expect(Self.isClose(control2, MermaidPoint(15.5228, 20)))
        #expect(Self.isClose(end, MermaidPoint(10, 20)))

        #expect(try shapes.element(at: 3).segments == [
            .move(MermaidPoint(0, -32.67)), .line(MermaidPoint(52.27, 0)), .line(MermaidPoint(0, 32.67)),
            .line(MermaidPoint(-52.27, 0)), .close,
        ])
        #expect(try shapes.element(at: 4).segments == [.move(MermaidPoint(1, 2)), .line(MermaidPoint(3, 4))])
    }

    // MARK: - 樣式

    @Test("style 屬性蓋過同名屬性;使用者自訂的十六進位、rgb()、具名色照原色")
    func styleOverridesAttributesAndKeepsLiteralColors() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg("""
        <rect width="1" height="1" fill="#000" style="fill:#f9f;stroke:#333;stroke-width:4px"/>\
        <rect width="1" height="1" fill="rgb(255, 0, 0)" stroke="red"/>
        """))
        let shapes = Self.shapes(drawing)
        try #require(shapes.count == 2)
        #expect(try shapes.element(at: 0).fill == .color(.rgba(MermaidRGBA(hex: 0xFF99FF)), opacity: 1))
        #expect(try shapes.element(at: 0).stroke == .color(.rgba(MermaidRGBA(hex: 0x333333)), opacity: 1))
        #expect(try shapes.element(at: 0).strokeWidth == 4)
        #expect(try shapes.element(at: 1).fill == .color(.rgba(MermaidRGBA(hex: 0xFF0000)), opacity: 1))
        #expect(try shapes.element(at: 1).stroke == .color(.rgba(MermaidRGBA(hex: 0xFF0000)), opacity: 1))
    }

    @Test("群組的填色、筆畫、虛線、不透明度往下繼承;currentColor 取 color")
    func inheritsPresentationFromGroups() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg("""
        <g stroke="var(--_l)" stroke-dasharray="4 4" stroke-linejoin="round" opacity="0.5">\
        <path d="M0 0L1 1" fill="currentColor" fill-opacity="0.5"/></g>
        """, rootStyle: "color:var(--_fg)"))
        let shape = try #require(Self.shapes(drawing).first)
        #expect(shape.stroke == .color(Self.line, opacity: 0.5))
        #expect(shape.fill == .color(Self.foreground, opacity: 0.25))
        #expect(shape.dashPattern == [4, 4])
        #expect(shape.lineJoin == .round)
    }

    @Test("color-mix 保留兩個色票與比例，等色票代換時再混")
    func parsesColorMix() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg(
            "<rect width=\"1\" height=\"1\" stroke=\"color-mix(in srgb,var(--_a) 75%,var(--_bg))\"/>",
            rootStyle: "--_a:var(--pele-surface-alt,#e6e6e6);--_bg:var(--pele-bg,#fff)"
        ))
        let shape = try #require(Self.shapes(drawing).first)
        #expect(shape.stroke == .color(.mix(
            .token("surface-alt", fallback: .rgba(MermaidRGBA(hex: 0xE6E6E6))),
            firstWeight: 0.75,
            .token("bg", fallback: .rgba(MermaidRGBA(hex: 0xFFFFFF)))
        ), opacity: 1))

        // 只有第二個顏色帶比例時，第一個占其餘的比例。
        let secondWeighted = try MermaidDrawing.parse(svg: Self.svg(
            "<rect width=\"1\" height=\"1\" fill=\"color-mix(in srgb, #000, #fff 25%)\"/>"
        ))
        #expect(Self.shapes(secondWeighted).first?.fill == .color(.mix(
            .rgba(MermaidRGBA(hex: 0x000000)), firstWeight: 0.75, .rgba(MermaidRGBA(hex: 0xFFFFFF))
        ), opacity: 1))
    }

    @Test("none 與 transparent 都不畫;漸層等 url() 填色無法畫就回報")
    func handlesNoneAndRejectsURLPaint() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg(
            "<rect width=\"1\" height=\"1\" fill=\"transparent\" stroke=\"none\"/>"
        ))
        let shape = try #require(Self.shapes(drawing).first)
        #expect(shape.fill == .none)
        #expect(shape.stroke == .none)

        #expect(throws: MermaidSVGError.unsupportedPaint("url(#gradient)")) {
            try MermaidDrawing.parse(svg: Self.svg("<rect width=\"1\" height=\"1\" fill=\"url(#gradient)\"/>"))
        }
    }

    // MARK: - 文字

    @Test("標題:tspan 的座標、粗體(經 --_tw 變數)、置中")
    func parsesTitleTspan() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg(
            "<text font-weight=\"var(--_tw)\" text-anchor=\"middle\" xml:space=\"preserve\"><tspan x=\"177\" y=\"25.6\">連線</tspan></text>",
            rootStyle: "--_tw:var(--pele-title-weight,bold)"
        ))
        let text = try #require(Self.texts(drawing).first)
        try #require(text.lines.count == 1)
        #expect(try text.lines.element(at: 0).origin == MermaidPoint(177, 25.6))
        #expect(try text.lines.element(at: 0).anchor == .middle)
        #expect(try text.lines.element(at: 0).spans.map(\.text) == ["連線"])
        #expect(try text.lines.element(at: 0).spans.first?.isBold == true)
    }

    @Test("沒有座標的 tspan 接在同一行，有座標的另起一行;實體字元還原")
    func splitsTspansIntoLinesAndRuns() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg("""
        <text x="5" y="10">a <tspan font-style="italic">b</tspan> &amp; c</text>\
        <text x="0" y="0"><tspan x="0" y="10">one</tspan> <tspan x="0" y="30" font-family="var(--_fm)">&lt;two&gt;</tspan></text>
        """, rootStyle: "--_fm:var(--pele-font-mono,monospace)"))
        let texts = Self.texts(drawing)
        try #require(texts.count == 2)

        let inline = try texts.element(at: 0).lines
        try #require(inline.count == 1)
        #expect(try inline.element(at: 0).origin == MermaidPoint(5, 10))
        #expect(try inline.element(at: 0).spans.map(\.text) == ["a ", "b", " & c"])
        #expect(try inline.element(at: 0).spans.map(\.isItalic) == [false, true, false])

        let stacked = try texts.element(at: 1).lines
        try #require(stacked.count == 2)
        #expect(stacked.map(\.origin) == [MermaidPoint(0, 10), MermaidPoint(0, 30)])
        #expect(stacked.map { $0.spans.map(\.text) } == [["one"], ["<two>"]])
        #expect(try stacked.element(at: 1).spans.first?.isMonospaced == true)
    }

    @Test("只給 y 的 tspan 另起一行，x 沿用上一行")
    func tspanWithOnlyYStartsLineAtPreviousX() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg(
            "<text x=\"5\" y=\"0\"><tspan y=\"10\">a</tspan><tspan y=\"30\">b</tspan></text>"
        ))
        let text = try #require(Self.texts(drawing).first)
        #expect(text.lines.map(\.origin) == [MermaidPoint(5, 10), MermaidPoint(5, 30)])
    }

    @Test("巢狀群組的不透明度相乘")
    func multipliesNestedGroupOpacity() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg(
            "<g opacity=\"0.5\"><g style=\"opacity:0.5\"><rect width=\"1\" height=\"1\" fill=\"#fff\"/></g></g>"
        ))
        let shape = try #require(Self.shapes(drawing).first)
        #expect(shape.fill == .color(.rgba(MermaidRGBA(hex: 0xFFFFFF)), opacity: 0.25))
    }

    // MARK: - 變形

    @Test("巢狀群組的 translate 與 rotate 依序疊加;rotate 可指定中心")
    func composesNestedTransforms() throws {
        let drawing = try MermaidDrawing.parse(svg: Self.svg("""
        <g transform="translate(40,8)"><g transform="translate(10 2) rotate(90)"><path d="M0 0L1 0"/></g></g>\
        <text x="0" y="0" transform="rotate(-90 -16 50)">y</text>
        """))
        let shape = try #require(Self.shapes(drawing).first)
        #expect(Self.isClose(shape.transform.applied(to: MermaidPoint(1, 0)), MermaidPoint(50, 11)))

        let text = try #require(Self.texts(drawing).first)
        // 繞 (-16, 50) 逆時針轉 90°:(-16, 51) → (-15, 50)。
        #expect(Self.isClose(text.transform.applied(to: MermaidPoint(-16, 51)), MermaidPoint(-15, 50)))
    }

    // MARK: - 不支援的內容

    @Test("含 foreignObject 要退回 WebKit 快照")
    func foreignObjectRequiresWebFallback() {
        #expect(throws: MermaidSVGError.requiresWebFallback(element: "foreignObject")) {
            try MermaidDrawing.parse(svg: Self.svg("<g><foreignObject width=\"10\" height=\"10\"><div>x</div></foreignObject></g>"))
        }
    }

    @Test("圖片與 style 元素不畫，回報不支援;title、desc、defs 略過;a 當群組")
    func reportsUnsupportedElementsAndSkipsMetadata() throws {
        #expect(throws: MermaidSVGError.unsupportedElement("image")) {
            try MermaidDrawing.parse(svg: Self.svg("<image href=\"x.png\"/>"))
        }
        #expect(throws: MermaidSVGError.unsupportedElement("style")) {
            try MermaidDrawing.parse(svg: Self.svg("<style>rect{fill:red}</style>"))
        }

        let drawing = try MermaidDrawing.parse(svg: Self.svg("""
        <title>圖</title><desc>說明</desc><defs><linearGradient id="g"><stop offset="0"/></linearGradient></defs>\
        <a href="#x"><rect width="1" height="1"/></a>
        """))
        #expect(Self.shapes(drawing).count == 1)
        #expect(drawing.commands.count == 1)
    }

    @Test("標籤沒有關閉就是格式錯誤")
    func rejectsMalformedMarkup() {
        #expect(throws: MermaidSVGError.self) {
            try MermaidDrawing.parse(svg: "<svg width=\"1\" height=\"1\"><g>")
        }
    }
}
