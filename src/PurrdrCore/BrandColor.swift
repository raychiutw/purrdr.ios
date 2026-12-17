import Foundation

public enum BrandColor {
    public static let light = ThemeColor(red: 0x6D, green: 0xB1, blue: 0x9A)
    public static let dark = ThemeColor(red: 0x6D, green: 0xB1, blue: 0x9A)
    public static let lightHighContrast = ThemeColor(red: 0x17, green: 0x58, blue: 0x42)
    public static let darkHighContrast = ThemeColor(red: 0xC6, green: 0xE1, blue: 0xD8)

    /// 流量圖 Wi-Fi 的淺色值(使用者 2026-12-18 決定):全 app 唯一保留的非主色綠,具名圖表色;`ColorHexGuardTests` 只放行這一行。
    public static let dataUsageWifi = ThemeColor(red: 0x21, green: 0x7A, blue: 0x5C)

    public static let lightHex = "#6DB19A"
    public static let darkHex = "#6DB19A"
}
