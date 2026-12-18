import Foundation

/// SVG／CSS 具名色(`green`、`lime`…)到 RGB 的對照表:解析使用者 Mermaid 圖時用的資料,不是 app 畫的顏色。
/// 獨立成檔,`ColorHexGuardTests` 以整檔列為色碼例外(檔內只准有這一個型別)。
enum MermaidNamedColors {
    static let table: [String: UInt32] = [
        "black": 0x000000, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF,
        "yellow": 0xFFFF00, "orange": 0xFFA500, "purple": 0x800080, "gray": 0x808080, "grey": 0x808080,
        "pink": 0xFFC0CB, "cyan": 0x00FFFF, "aqua": 0x00FFFF, "magenta": 0xFF00FF, "fuchsia": 0xFF00FF,
        "lime": 0x00FF00, "navy": 0x000080, "teal": 0x008080, "maroon": 0x800000, "olive": 0x808000,
        "silver": 0xC0C0C0, "brown": 0xA52A2A, "gold": 0xFFD700, "lightgray": 0xD3D3D3, "lightgrey": 0xD3D3D3,
        "darkgray": 0xA9A9A9, "darkgrey": 0xA9A9A9, "lightblue": 0xADD8E6, "lightgreen": 0x90EE90,
    ]
}
