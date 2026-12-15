import Foundation

public enum BrandColor {
    public static let hex = "#258B69"
    public static let theme = ThemeColor(red: 0x25, green: 0x8B, blue: 0x69)

    private static let black = ThemeColor(red: 0, green: 0, blue: 0)
    private static let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)

    public static let accentLight = theme.mixed(with: black, amount: 0.12)
    public static let accentDark = theme.mixed(with: white, amount: 0.20)
    /// 承載小字、且要落在最亮的深色表面(`#3A3A3C` 選取列)上的深色值:混白 33%,對 `#3A3A3C` 4.54:1。
    public static let accentTextDark = theme.mixed(with: white, amount: 0.33)
    public static let accentLightHighContrast = theme.mixed(with: black, amount: 0.37)
    public static let accentDarkHighContrast = theme.mixed(with: white, amount: 0.74)
}
