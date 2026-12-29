import PurrdrCore
import Testing

/// 看不見的字元(#1704):畫面上看到的字和實際執行的可能不同。
@Suite("看不見的字元")
struct InvisibleCharactersTests {
    struct Case: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var text: String
    }

    nonisolated static let visible: [Case] = [
        .init(testDescription: "一般指令", text: "rm -rf build && echo \"done\""),
        .init(testDescription: "換行與縮排", text: "if x {\n\ty()\n    z()\n}"),
        .init(testDescription: "Windows 換行", text: "a\r\nb"),
        .init(testDescription: "中文與全形空白", text: "刪除「暫存」資料夾　好嗎?"),
        .init(testDescription: "組合字元的注音與重音", text: "e\u{0301} ㄅㄚˋ"),
        .init(testDescription: "表情符號加變化選擇符", text: "\u{2764}\u{FE0F} \u{2702}\u{FE0F}"),
        .init(testDescription: "家庭", text: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"),
        .init(testDescription: "膚色加 ZWJ", text: "\u{1F9D1}\u{1F3FD}\u{200D}\u{1F680}"),
        .init(testDescription: "彩虹旗", text: "\u{1F3F3}\u{FE0F}\u{200D}\u{1F308}"),
        .init(testDescription: "國旗", text: "\u{1F1F9}\u{1F1FC}"),
        .init(testDescription: "地區旗(蘇格蘭)", text: "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"),
        .init(testDescription: "鍵帽", text: "1\u{FE0F}\u{20E3} #\u{FE0F}\u{20E3}"),
        .init(testDescription: "漢字異體字選擇符", text: "葛\u{E0100}飾"),
    ]

    nonisolated static let hidden: [Case] = [
        .init(testDescription: "零寬空白", text: "rm\u{200B} -rf"),
        .init(testDescription: "不換行零寬(BOM)", text: "\u{FEFF}ls"),
        .init(testDescription: "方向覆寫", text: "echo \u{202E}txt.sh"),
        .init(testDescription: "方向隔離", text: "a\u{2066}b\u{2069}"),
        .init(testDescription: "軟連字號", text: "pass\u{00AD}wd"),
        .init(testDescription: "ESC 控制字元", text: "a\u{1B}[8mhidden"),
        .init(testDescription: "NUL", text: "a\u{0}b"),
        .init(testDescription: "單獨的 CR", text: "safe\rrm -rf /"),
        .init(testDescription: "行分隔符", text: "a\u{2028}b"),
        .init(testDescription: "韓文填充字元", text: "a\u{3164}b"),
        .init(testDescription: "字母間的 ZWJ", text: "a\u{200D}b"),
        .init(testDescription: "表情符號後面接字母的 ZWJ", text: "\u{1F468}\u{200D}b"),
        .init(testDescription: "字母後的變化選擇符", text: "a\u{FE0F}"),
        .init(testDescription: "數字後的變化選擇符但不是鍵帽", text: "1\u{FE0F}0"),
        .init(testDescription: "藏字的標籤字元", text: "ok\u{E0072}\u{E006D}"),
        .init(testDescription: "黑旗夾帶任意標籤", text: "\u{1F3F4}\u{E0072}\u{E006D}\u{E007F}"),
    ]

    @Test("正常文字不誤判", arguments: visible)
    func visibleText(_ row: Case) {
        #expect(!InvisibleCharacters.isPresent(in: row.text))
    }

    @Test("看不見的字元都抓得到", arguments: hidden)
    func hiddenText(_ row: Case) {
        #expect(InvisibleCharacters.isPresent(in: row.text))
    }
}
