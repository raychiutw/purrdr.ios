/// 一個色值(sRGB)。整數字面值寫法:`0xRRGGBB`。
struct RGB: Hashable, Sendable, ExpressibleByIntegerLiteral {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    init(integerLiteral value: UInt32) {
        red = UInt8((value >> 16) & 0xFF)
        green = UInt8((value >> 8) & 0xFF)
        blue = UInt8(value & 0xFF)
    }

    /// `#RRGGBB`(大寫)。
    var hex: String {
        "#" + [red, green, blue].map { String($0 >> 4, radix: 16) + String($0 & 0xF, radix: 16) }.joined().uppercased()
    }
}

/// 四種外觀各一個值,依序:淺色、深色、淺色增加對比、深色增加對比。
struct Shade: Hashable, Sendable {
    var light: RGB
    var dark: RGB
    var lightHighContrast: RGB
    var darkHighContrast: RGB

    init(_ light: RGB, _ dark: RGB, _ lightHighContrast: RGB, _ darkHighContrast: RGB) {
        self.light = light
        self.dark = dark
        self.lightHighContrast = lightHighContrast
        self.darkHighContrast = darkHighContrast
    }
}

/// 四種外觀各一個不透明度(半透明的系統色用)。
struct Opacity: Hashable, Sendable {
    var light: Double
    var dark: Double
    var lightHighContrast: Double
    var darkHighContrast: Double

    init(_ light: Double, _ dark: Double, _ lightHighContrast: Double, _ darkHighContrast: Double) {
        self.light = light
        self.dark = dark
        self.lightHighContrast = lightHighContrast
        self.darkHighContrast = darkHighContrast
    }

    static let opaque = Opacity(1, 1, 1, 1)
}
