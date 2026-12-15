import Foundation

/// 不透明的 sRGB 顏色。
public struct ThemeColor: Hashable, Sendable, CustomStringConvertible {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `#RGB` 或 `#RRGGBB`。
    public init?(hex: String) {
        guard hex.hasPrefix("#") else { return nil }
        var digits = String(hex.dropFirst())
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: UInt8(value >> 16 & 0xff), green: UInt8(value >> 8 & 0xff), blue: UInt8(value & 0xff))
    }

    /// 往 `other` 混合 `amount`(0 是自己、1 是 `other`),各分量四捨五入。
    public func mixed(with other: ThemeColor, amount: Double) -> ThemeColor {
        func channel(_ from: UInt8, _ to: UInt8) -> UInt8 {
            UInt8(min(255, max(0, (Double(from) * (1 - amount) + Double(to) * amount).rounded())))
        }
        return ThemeColor(red: channel(red, other.red), green: channel(green, other.green), blue: channel(blue, other.blue))
    }

    public var description: String { String(format: "#%02x%02x%02x", red, green, blue) }

    /// WCAG 2 相對亮度。
    var luminance: Double {
        func channel(_ value: UInt8) -> Double {
            let normalized = Double(value) / 255
            return normalized <= 0.04045 ? normalized / 12.92 : pow((normalized + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// WCAG 2 對比(1～21)。
    public func contrastRatio(with other: ThemeColor) -> Double {
        let (ownLuminance, otherLuminance) = (luminance, other.luminance)
        return (max(ownLuminance, otherLuminance) + 0.05) / (min(ownLuminance, otherLuminance) + 0.05)
    }
}
