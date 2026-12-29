/// 文字裡有沒有看不見、卻會改變實際內容的字元(#1704):控制字元、零寬字元、改變文字方向的字元、行分隔符與標籤字元等。
/// 一般換行與縮排、表情符號的組合序列、漢字的異體字選擇符不算。
public enum InvisibleCharacters {
    public static func isPresent(in text: String) -> Bool {
        // RGI 的三面地區旗(黑旗加標籤字元)是正常的表情符號;其他標籤序列看不出夾帶了什麼,一律算看不見。
        var scalars = Array(text.unicodeScalars)[...]
        var previous: Unicode.Scalar?
        /// 略過變化選擇符與膚色之後的前一個字元:ZWJ 要接在表情符號後面。
        var base: Unicode.Scalar?
        while let scalar = scalars.popFirst() {
            if scalar == "\u{1F3F4}", let flag = regionFlagTags.first(where: { scalars.starts(with: $0) }) {
                scalars = scalars.dropFirst(flag.count)
            } else if !isAllowed(scalar, previous: previous, base: base, rest: scalars) {
                return true
            }
            previous = scalar
            if !scalar.properties.isVariationSelector && !scalar.properties.isEmojiModifier { base = scalar }
        }
        return false
    }

    /// 英格蘭、蘇格蘭、威爾斯旗在黑旗後面的標籤字元。
    private static let regionFlagTags: [[Unicode.Scalar]] = ["gbeng", "gbsct", "gbwls"].map { code in
        code.unicodeScalars.compactMap { Unicode.Scalar(0xE0000 + $0.value) } + ["\u{E007F}"]
    }

    private static func isAllowed(
        _ scalar: Unicode.Scalar, previous: Unicode.Scalar?, base: Unicode.Scalar?, rest: ArraySlice<Unicode.Scalar>
    ) -> Bool {
        switch scalar {
        case "\n", "\t": true
        case "\r": rest.first == "\n"
        case "\u{200D}": isPictograph(base) && isPictograph(rest.first)
        default:
            if scalar.properties.isVariationSelector {
                isAllowedSelector(scalar, after: previous, rest: rest)
            } else {
                !isInvisible(scalar)
            }
        }
    }

    /// 變化選擇符只能接在表情符號(鍵帽的數字與 `#`、`*` 要真的組成鍵帽)或漢字後面。
    private static func isAllowedSelector(_ selector: Unicode.Scalar, after previous: Unicode.Scalar?, rest: ArraySlice<Unicode.Scalar>) -> Bool {
        guard let previous else { return false }
        if previous.properties.isIdeographic { return true }
        guard selector == "\u{FE0E}" || selector == "\u{FE0F}" else { return false }
        return isPictograph(previous) || (previous.properties.isEmoji && rest.first == "\u{20E3}")
    }

    /// 非 ASCII 的表情符號(數字與 `#`、`*` 雖然帶 Emoji 屬性,單獨出現只是一般文字)。
    private static func isPictograph(_ scalar: Unicode.Scalar?) -> Bool {
        guard let scalar else { return false }
        return !scalar.isASCII && scalar.properties.isEmoji
    }

    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        // 預設可忽略:零寬、方向控制、軟連字號、填充字元、標籤字元等;另加行間註解的三個控制符。
        default: scalar.properties.isDefaultIgnorableCodePoint || (0xFFF9...0xFFFB).contains(scalar.value)
        }
    }
}
