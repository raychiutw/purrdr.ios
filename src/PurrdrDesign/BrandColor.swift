/// 品牌綠的唯一來源(#1416):淺色與深色都是 app icon 的綠;增加對比另計。
/// Asset Catalog 的 `AccentColor` 與 app icon 只能寫字面值,由 `BrandColorUsageTests` 比對。
enum BrandColor {
    static let light: RGB = 0x6DB19A
    static let dark: RGB = 0x6DB19A
    /// 深色外觀的綠底填色(白字 ≥ 4.5:1):與 `dark` 同色相同飽和度,只降亮度(使用者 2026-12-25)。
    static let darkFill: RGB = 0x44816C
    static let lightHighContrast: RGB = 0x175842
    static let darkHighContrast: RGB = 0xC6E1D8
    /// 淺色外觀裡細的東西(文字、連結、勾勾、列圖示、系統 tint)用的深綠;大面積填色用 `light`(使用者 2026-12-23)。
    static let deep: RGB = 0x28705A
}
