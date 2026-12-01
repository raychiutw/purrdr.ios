import Foundation

extension MermaidDrawing {
    /// 解析 pele 輸出的 SVG 子集。
    public static func parse(svg: String) throws(MermaidSVGError) -> MermaidDrawing {
        MermaidDrawing(size: MermaidSize(width: 0, height: 0), viewBox: MermaidRect(x: 0, y: 0, width: 0, height: 0), commands: [])
    }
}
