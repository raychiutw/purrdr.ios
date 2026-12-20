import Foundation

/// 終端機配色(#1506):16 色編號、背景、前景。純值,與 UIKit 無關。
///
/// 只管 0–15 號:256 色的 16–255 與 24-bit 色碼各終端機一致,不受配色影響。
/// 各套的色值出處(MIT 授權,授權全文登記在 `licenses.json`,#802):
/// - Dracula:https://github.com/dracula/dracula-theme(「Dracula Theme」,MIT)
/// - Solarized Dark／Light:https://github.com/altercation/solarized(Ethan Schoonover,MIT);
///   ANSI 對應依作者的終端機對照(0–15 對 base02、red…base3),淺色版前景用 base01(對比 4.99,base00 只有 4.13)。
/// - 預設:app 原本就用的配色(SwiftTerm 的 `defaultInstalledColors`,黑底、淺灰字)。
/// - 淺色:Purrdr 自己定義,不抄自任何來源。
public struct TerminalColorScheme: Hashable, Sendable, Identifiable {
    public let id: String
    /// 畫面顯示名稱的英文原文(畫面端以 `LocalizedStringKey` 翻譯)。
    public let name: String
    /// 0–15 號顏色(0–7 一般、8–15 亮色)。
    public let ansi: [ThemeColor]
    public let background: ThemeColor
    public let foreground: ThemeColor

    public static let defaultID = "default"

    /// 背景偏亮(終端機外框與按鍵列跟著用淺色外觀)。
    public var isLight: Bool { background.contrastRatio(with: ThemeColor(red: 0, green: 0, blue: 0)) > 7 }

    /// 認不得或沒有的識別退回預設。
    public static func scheme(for id: String?) -> TerminalColorScheme {
        all.first { $0.id == id } ?? standard
    }

    /// 預設(現在的配色)。
    public static let standard = TerminalColorScheme(
        id: defaultID, name: "Default",
        ansi: [
            ThemeColor(red: 0, green: 0, blue: 0),
            ThemeColor(red: 153, green: 0, blue: 1),
            ThemeColor(red: 0, green: 166, blue: 3),
            ThemeColor(red: 153, green: 153, blue: 0),
            ThemeColor(red: 3, green: 0, blue: 178),
            ThemeColor(red: 178, green: 0, blue: 178),
            ThemeColor(red: 0, green: 165, blue: 178),
            ThemeColor(red: 191, green: 191, blue: 191),
            ThemeColor(red: 138, green: 137, blue: 138),
            ThemeColor(red: 229, green: 0, blue: 1),
            ThemeColor(red: 0, green: 216, blue: 0),
            ThemeColor(red: 229, green: 229, blue: 0),
            ThemeColor(red: 7, green: 0, blue: 254),
            ThemeColor(red: 229, green: 0, blue: 229),
            ThemeColor(red: 0, green: 229, blue: 229),
            ThemeColor(red: 229, green: 229, blue: 229),
        ],
        background: ThemeColor(red: 0, green: 0, blue: 0),
        foreground: ThemeColor(red: 235, green: 235, blue: 235))

    public static let all: [TerminalColorScheme] = [standard, dracula, solarizedDark, solarizedLight, light]

    static let dracula = TerminalColorScheme(
        id: "dracula", name: "Dracula",
        ansi: [
            ThemeColor(red: 0x21, green: 0x22, blue: 0x2c),
            ThemeColor(red: 0xff, green: 0x55, blue: 0x55),
            ThemeColor(red: 0x50, green: 0xfa, blue: 0x7b),
            ThemeColor(red: 0xf1, green: 0xfa, blue: 0x8c),
            ThemeColor(red: 0xbd, green: 0x93, blue: 0xf9),
            ThemeColor(red: 0xff, green: 0x79, blue: 0xc6),
            ThemeColor(red: 0x8b, green: 0xe9, blue: 0xfd),
            ThemeColor(red: 0xf8, green: 0xf8, blue: 0xf2),
            ThemeColor(red: 0x62, green: 0x72, blue: 0xa4),
            ThemeColor(red: 0xff, green: 0x6e, blue: 0x6e),
            ThemeColor(red: 0x69, green: 0xff, blue: 0x94),
            ThemeColor(red: 0xff, green: 0xff, blue: 0xa5),
            ThemeColor(red: 0xd6, green: 0xac, blue: 0xff),
            ThemeColor(red: 0xff, green: 0x92, blue: 0xdf),
            ThemeColor(red: 0xa4, green: 0xff, blue: 0xff),
            ThemeColor(red: 0xff, green: 0xff, blue: 0xff),
        ],
        background: ThemeColor(red: 0x28, green: 0x2a, blue: 0x36),
        foreground: ThemeColor(red: 0xf8, green: 0xf8, blue: 0xf2))

    static let solarizedDark = TerminalColorScheme(
        id: "solarized-dark", name: "Solarized Dark",
        ansi: [
            ThemeColor(red: 0x07, green: 0x36, blue: 0x42),
            ThemeColor(red: 0xdc, green: 0x32, blue: 0x2f),
            ThemeColor(red: 0x85, green: 0x99, blue: 0x00),
            ThemeColor(red: 0xb5, green: 0x89, blue: 0x00),
            ThemeColor(red: 0x26, green: 0x8b, blue: 0xd2),
            ThemeColor(red: 0xd3, green: 0x36, blue: 0x82),
            ThemeColor(red: 0x2a, green: 0xa1, blue: 0x98),
            ThemeColor(red: 0xee, green: 0xe8, blue: 0xd5),
            ThemeColor(red: 0x00, green: 0x2b, blue: 0x36),
            ThemeColor(red: 0xcb, green: 0x4b, blue: 0x16),
            ThemeColor(red: 0x58, green: 0x6e, blue: 0x75),
            ThemeColor(red: 0x65, green: 0x7b, blue: 0x83),
            ThemeColor(red: 0x83, green: 0x94, blue: 0x96),
            ThemeColor(red: 0x6c, green: 0x71, blue: 0xc4),
            ThemeColor(red: 0x93, green: 0xa1, blue: 0xa1),
            ThemeColor(red: 0xfd, green: 0xf6, blue: 0xe3),
        ],
        background: ThemeColor(red: 0x00, green: 0x2b, blue: 0x36),
        foreground: ThemeColor(red: 0x83, green: 0x94, blue: 0x96))

    static let solarizedLight = TerminalColorScheme(
        id: "solarized-light", name: "Solarized Light",
        ansi: [
            ThemeColor(red: 0x07, green: 0x36, blue: 0x42),
            ThemeColor(red: 0xdc, green: 0x32, blue: 0x2f),
            ThemeColor(red: 0x85, green: 0x99, blue: 0x00),
            ThemeColor(red: 0xb5, green: 0x89, blue: 0x00),
            ThemeColor(red: 0x26, green: 0x8b, blue: 0xd2),
            ThemeColor(red: 0xd3, green: 0x36, blue: 0x82),
            ThemeColor(red: 0x2a, green: 0xa1, blue: 0x98),
            ThemeColor(red: 0xee, green: 0xe8, blue: 0xd5),
            ThemeColor(red: 0x00, green: 0x2b, blue: 0x36),
            ThemeColor(red: 0xcb, green: 0x4b, blue: 0x16),
            ThemeColor(red: 0x58, green: 0x6e, blue: 0x75),
            ThemeColor(red: 0x65, green: 0x7b, blue: 0x83),
            ThemeColor(red: 0x83, green: 0x94, blue: 0x96),
            ThemeColor(red: 0x6c, green: 0x71, blue: 0xc4),
            ThemeColor(red: 0x93, green: 0xa1, blue: 0xa1),
            ThemeColor(red: 0xfd, green: 0xf6, blue: 0xe3),
        ],
        background: ThemeColor(red: 0xfd, green: 0xf6, blue: 0xe3),
        foreground: ThemeColor(red: 0x58, green: 0x6e, blue: 0x75))

    static let light = TerminalColorScheme(
        id: "light", name: "Light",
        ansi: [
            ThemeColor(red: 0x1f, green: 0x23, blue: 0x28),
            ThemeColor(red: 0xc4, green: 0x16, blue: 0x1c),
            ThemeColor(red: 0x0f, green: 0x7b, blue: 0x2f),
            ThemeColor(red: 0x8a, green: 0x5a, blue: 0x00),
            ThemeColor(red: 0x1f, green: 0x5f, blue: 0xd1),
            ThemeColor(red: 0x9b, green: 0x2f, blue: 0xb0),
            ThemeColor(red: 0x0a, green: 0x74, blue: 0x80),
            ThemeColor(red: 0x6e, green: 0x77, blue: 0x81),
            ThemeColor(red: 0x57, green: 0x60, blue: 0x6a),
            ThemeColor(red: 0xa8, green: 0x07, blue: 0x0f),
            ThemeColor(red: 0x0b, green: 0x66, blue: 0x23),
            ThemeColor(red: 0x6f, green: 0x47, blue: 0x00),
            ThemeColor(red: 0x1a, green: 0x4f, blue: 0xb0),
            ThemeColor(red: 0x7e, green: 0x22, blue: 0xa0),
            ThemeColor(red: 0x08, green: 0x5f, blue: 0x69),
            ThemeColor(red: 0x8c, green: 0x95, blue: 0x9f),
        ],
        background: ThemeColor(red: 0xff, green: 0xff, blue: 0xff),
        foreground: ThemeColor(red: 0x1f, green: 0x23, blue: 0x28))
}
