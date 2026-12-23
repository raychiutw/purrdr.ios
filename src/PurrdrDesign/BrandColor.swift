/// 品牌綠的唯一來源(#1416):淺色與深色都是 app icon 的綠;增加對比另計。
/// Asset Catalog 的 `AccentColor` 與 app icon 只能寫字面值,由 `BrandColorUsageTests` 比對。
enum BrandColor {
    static let light: RGB = 0x6DB19A
    static let dark: RGB = 0x6DB19A
    static let lightHighContrast: RGB = 0x175842
    static let darkHighContrast: RGB = 0xC6E1D8
    /// 淺色外觀裡細的東西(文字、連結、勾勾、列圖示、系統 tint)用的深綠;大面積填色用 `light`(使用者 2026-12-23)。
    static let deep: RGB = 0x28705A

    /// 流量圖 Wi-Fi 的淺色值(使用者 2026-12-18 決定):全 app 唯一保留的非主色綠,具名圖表色;`ColorHexGuardTests` 只放行這一行。
    static let dataUsageWifi: RGB = 0x217A5C
}
