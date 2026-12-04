/// 對比檢查用的系統背景色(淺色、深色、各自的增加對比版本);只用來算對比,不是 app 指定的底色。
public enum ContrastBackdrops {
    private static let light = [
        ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), ThemeColor(red: 0xF2, green: 0xF2, blue: 0xF7),
        ThemeColor(red: 0xEF, green: 0xEF, blue: 0xF0),
    ]
    private static let lightHighContrast = [
        ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), ThemeColor(red: 0xEB, green: 0xEB, blue: 0xF0),
        ThemeColor(red: 0xEF, green: 0xEF, blue: 0xF0),
    ]
    private static let dark = [
        ThemeColor(red: 0x00, green: 0x00, blue: 0x00), ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E),
        ThemeColor(red: 0x2C, green: 0x2C, blue: 0x2E), ThemeColor(red: 0x3A, green: 0x3A, blue: 0x3C),
    ]
    private static let darkHighContrast = [
        ThemeColor(red: 0x00, green: 0x00, blue: 0x00), ThemeColor(red: 0x24, green: 0x24, blue: 0x26),
        ThemeColor(red: 0x36, green: 0x36, blue: 0x38), ThemeColor(red: 0x44, green: 0x44, blue: 0x46),
    ]

    /// 依深淺色與增加對比取一組背景。
    public static func backgrounds(isDark: Bool, highContrast: Bool) -> [ThemeColor] {
        switch (isDark, highContrast) {
        case (false, false): light
        case (true, false): dark
        case (false, true): lightHighContrast
        case (true, true): darkHighContrast
        }
    }
}
