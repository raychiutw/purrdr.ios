/// Demo「show preview」的 HTML 範例用的顏色(CSS 色碼):淺色與深色外觀各一個。
/// Demo 是可攜核心,不依賴色票模組;由 composition root 注入。
public struct DemoPreviewColors: Sendable {
    public var light: String
    public var dark: String

    public init(light: String, dark: String) {
        self.light = light
        self.dark = dark
    }
}
