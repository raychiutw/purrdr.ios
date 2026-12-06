import Foundation
import Testing
@testable import PurrdrCore

/// 引用回覆的格式(#894,spec #888 A8):Agent 訊息的一段話轉成 `>` 引用。
@Suite("引用回覆格式")
struct QuoteReplyTests {
    @Test("多行引用:每一行加 `> `,空行是 `>`,頭尾空白行去掉")
    func multilineFormat() {
        #expect(QuoteReply.quote("\nFirst line\n\nThird line\n- item\n\n") == "> First line\n>\n> Third line\n> - item")
    }

    @Test("Markdown 硬換行(行尾兩個空格)保留,最後一行與空白行的尾端空白去掉")
    func keepsHardLineBreak() {
        #expect(QuoteReply.quote("first  \nsecond   \n   \nthird  ") == "> first  \n> second\n>\n> third")
    }

    @Test("CRLF 與單獨的 CR 都當換行")
    func lineEndings() {
        #expect(QuoteReply.quote("a\r\nb\rc") == "> a\n> b\n> c")
    }

    @Test("原文本身已是引用:再包一層")
    func nestedQuote() {
        #expect(QuoteReply.quote("> older") == "> > older")
    }

    @Test("只有空白:不引用")
    func blankIsNil() {
        #expect(QuoteReply.quote(" \n\t\n") == nil)
        #expect(QuoteReply.quote("\r\n") == nil)
    }

    @Test("接在原稿後面:原稿尾端不管有幾個換行,中間都只隔一個空行")
    func appendingNormalizesDraftTail() {
        #expect(QuoteReply.appending("A", to: "") == "> A\n\n")
        #expect(QuoteReply.appending("A", to: "先看這個") == "先看這個\n\n> A\n\n")
        #expect(QuoteReply.appending("A", to: "先看這個\n") == "先看這個\n\n> A\n\n")
        #expect(QuoteReply.appending("A", to: "先看這個\n\n\n") == "先看這個\n\n> A\n\n")
        #expect(QuoteReply.appending(" ", to: "原文") == nil)
    }
}
