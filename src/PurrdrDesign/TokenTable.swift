extension Token {
    /// **色值與規則的單一來源**(#1594):改一個顏色只改這裡的一行。
    /// `Shade` 依序是淺色、深色、淺色增加對比、深色增加對比。
    var tableSpec: TokenSpec {
        /// 深色 sheet 裡,與 sheet 底同值的底色抬高一階。
        let raised = TokenSpec.Elevated(dark: 0x262628, darkHighContrast: 0x2E2E30)
        /// 系統的 `systemBackground`／`systemGroupedBackground` 在 sheet 裡的約值。
        let sheetBase = TokenSpec.Elevated(dark: 0x1C1C1E, darkHighContrast: 0x242426)
        /// 前景出現的底:狀態與破壞性文字。
        let statusBackgrounds: [Token] = [.page, .surfaceChat, .surfaceCard, .surfaceList, .surfaceSelected, .surfaceRaised]
        let usageBackgrounds: [Token] = [.surfaceChat, .surfaceCard, .surfaceRaised]
        /// 程式碼只畫在程式碼區塊上。
        let codeBackgrounds: [Token] = [.surfaceRaised]
        /// 流量圖:grouped 頁面與它的卡片。
        let chartBackgrounds: [Token] = [.page, .surfaceCard]
        /// 品牌綠的四值(圖形與控制項著色)。
        let brand = Shade(BrandColor.light, BrandColor.dark, BrandColor.lightHighContrast, BrandColor.darkHighContrast)

        return switch self {
        case .page:
            TokenSpec(
                source: .system(.systemGroupedBackground, approximation: Shade(0xF2F2F7, 0x000000, 0xEBEBF0, 0x000000), elevated: sheetBase),
                role: .surface,
                usage: "頁面底(grouped 頁面、聊天列表頁)")
        case .surfaceChat:
            TokenSpec(
                source: .system(.systemBackground, approximation: Shade(0xFFFFFF, 0x000000, 0xFFFFFF, 0x000000), elevated: sheetBase),
                role: .surface,
                usage: "聊天畫面底")
        case .surfaceCard:
            TokenSpec(
                source: .system(.secondarySystemGroupedBackground, approximation: Shade(0xFFFFFF, 0x1C1C1E, 0xFFFFFF, 0x242426), elevated: .init(dark: 0x2C2C2E, darkHighContrast: 0x363638)),
                role: .surface, usage: "grouped 清單的列底與卡片")
        case .surfaceField:
            TokenSpec(
                source: .fixed(Shade(0xE3E3E8, 0x1C1C1E, 0xEBEBF0, 0x242426), elevated: raised),
                role: .surface, standsOut: .init(from: [.surfaceChat], minimum: 1.12),
                usage: "搜尋框與輸入欄底")
        case .surfaceList:
            TokenSpec(
                source: .fixed(Shade(0xE3E3E8, 0x1C1C1E, 0xFFFFFF, 0x242426), elevated: raised),
                // grouped 清單(頁面底 `page`)的列;白底(sheet、`appSheetList`)的清單列用 `surface-field`。
                role: .surface, standsOut: .init(from: [.page], minimum: 1.12),
                usage: "所有清單列底")
        case .surfaceSelected:
            // 原本的 neutralSelection(systemGray5)對 `surface-list` 淺色分不出、次要文字在深色不到 4.5:1,所以另定值(#1558)。
            // 列底抬高後,選取列改成比列底暗。
            TokenSpec(
                source: .fixed(Shade(0xFFFFFF, 0x262628, 0xEBEBF0, 0x19191B), elevated: .init(dark: 0x19191B, darkHighContrast: 0x19191B)),
                role: .surface, standsOut: .init(from: [.surfaceList], minimum: 1.12),
                usage: "寬視窗分欄裡選取中的清單列底")
        case .surfaceInset:
            // 只放在 `bubble-agent` 裡,不放在 sheet 底上,所以沒有 elevated。
            TokenSpec(
                source: .fixed(Shade(0xFFFFFF, 0x1C1C1E, 0xFFFFFF, 0x242426)),
                role: .surface, standsOut: .init(from: [.bubbleAgent], minimum: 1.1),
                usage: "Agent 泡泡裡的行內程式碼底")
        case .surfaceRaised:
            TokenSpec(
                source: .fixed(Shade(0xF2F2F7, 0x1C1C1E, 0xEBEBF0, 0x242426), elevated: raised),
                role: .surface, standsOut: .init(from: [.surfaceChat], minimum: 1.1),
                usage: "聊天裡泡泡外的區塊與卡片底")
        case .separator:
            TokenSpec(
                source: .system(.separator, approximation: Shade(0xC6C6C8, 0x38383A, 0x8E8E93, 0x8E8E93), elevated: .init(dark: 0x38383A, darkHighContrast: 0x8E8E93)),
                role: .decorative, usage: "列與列之間的分隔線(系統分隔線是半透明的;表格值是不透明版,列按下時的底色用它)")
        case .ink:
            TokenSpec(
                source: .system(.label, approximation: Shade(0x000000, 0xFFFFFF, 0x000000, 0xFFFFFF), elevated: .init(dark: 0xFFFFFF, darkHighContrast: 0xFFFFFF)),
                role: .text,
                on: [.page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceInset, .surfaceRaised, .bubbleAgent],
                usage: "主要文字")
        case .inkSecondary:
            TokenSpec(
                source: .fixed(Shade(0x636366, 0x8D8D93, 0x48484A, 0xC7C7CC)),
                role: .text,
                on: [.page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceRaised, .disabledFill],
                usage: "次要文字(副標、時間、狀態);停用按鈕的字")
        case .accent:
            // 增加對比:淺色不變深(上面是黑字),深色用較深的綠(上面是白字)。
            TokenSpec(
                source: .fixed(Shade(BrandColor.light, BrandColor.dark, BrandColor.light, BrandColor.lightHighContrast)),
                role: .surface, usage: "App 綠:所有綠底填色;不承載小字")
        case .onAccent:
            TokenSpec(
                source: .fixed(Shade(0x000000, 0xFFFFFF, 0x000000, 0xFFFFFF)),
                role: .text, on: [.accent], usage: "綠底上的字與符號")
        case .accentText:
            TokenSpec(
                source: .fixed(Shade(BrandColor.deep, BrandColor.dark, BrandColor.lightHighContrast, BrandColor.darkHighContrast)),
                role: .text, on: [.page, .surfaceChat, .surfaceCard, .surfaceList, .surfaceRaised, .bubbleAgent],
                usage: "綠色文字")
        case .bubbleUser:
            TokenSpec(source: .alias(.accent), role: .surface, usage: "使用者訊息泡泡")
        case .onBubbleUser:
            TokenSpec(source: .alias(.onAccent), role: .text, on: [.bubbleUser], usage: "使用者泡泡上的字")
        case .bubbleAgent:
            TokenSpec(
                source: .fixed(Shade(0xE9E9EB, 0x2C2C2E, 0xEBEBF0, 0x363638)),
                role: .surface, usage: "Agent 回覆泡泡")
        case .onBubbleAgent:
            TokenSpec(source: .alias(.ink), role: .text, on: [.bubbleAgent], usage: "Agent 泡泡上的字")
        case .statusWorking:
            TokenSpec(source: .alias(.accentText), role: .text, on: statusBackgrounds, usage: "工作中狀態點與文字")
        case .statusNeedsYou:
            TokenSpec(
                source: .fixed(Shade(0x9A4A00, 0xFFB35C, 0x6E3300, 0xFFD69E)),
                role: .text, on: statusBackgrounds, usage: "需要你:狀態點與文字")
        case .statusIdle:
            TokenSpec(
                source: .fixed(Shade(0x6E6E73, 0x8E8E93, 0x48484A, 0xAEAEB2)),
                role: .graphic, on: statusBackgrounds, usage: "完成、閒置狀態點")
        case .destructive:
            TokenSpec(
                source: .fixed(Shade(0xC70014, 0xFF8A82, 0x9C0010, 0xFFD3CF)),
                role: .text, on: statusBackgrounds, usage: "破壞性動作與錯誤文字")
        case .usageAmple:
            TokenSpec(source: .fixed(brand), role: .graphic, on: usageBackgrounds, usage: "用量環「充足」(70% 以下)")
        case .usageLow:
            // 深色(含增加對比)用系統橙(#649);淺色系統橙對白底不到 3:1 所以自訂。
            TokenSpec(
                source: .systemInDark(.orange, Shade(0x9E6E40, 0xFF9230, 0x7D5230, 0xFFA056), elevated: .init(dark: 0xFF9230, darkHighContrast: 0xFFA056)),
                role: .graphic, on: usageBackgrounds, usage: "用量環「偏高」(70% 起)")
        case .usageDepleted:
            TokenSpec(
                source: .fixed(Shade(0xB0645D, 0xC98078, 0x843D38, 0xEFAEA7)),
                role: .graphic, on: usageBackgrounds, usage: "用量環「將用完」(85% 起)")
        case .badge:
            TokenSpec(
                source: .fixed(Shade(0xD70015, 0xD70015, 0xA50011, 0xA50011)),
                role: .whiteTextFill, usage: "未讀標記與左滑紅色動作的底(白字)")
        case .disabledFill:
            TokenSpec(source: .alias(.surfaceField), role: .surface, usage: "停用按鈕底")
        case .quoteBar:
            TokenSpec(
                source: .fixed(Shade(0xC7C7CC, 0x545458, 0x8E8E93, 0x8E8E93)),
                role: .decorative, usage: "引用左側直線")
        case .avatar1:
            TokenSpec(source: .fixed(Shade(0x7A4E3D, 0x8A5A47, 0x5C3A2D, 0x5C3A2D)), role: .whiteTextFill, usage: "頭像底色(白字)")
        case .avatar2:
            TokenSpec(source: .fixed(Shade(0x3A5687, 0x46659A, 0x2B4166, 0x2B4166)), role: .whiteTextFill, usage: "頭像底色(白字)")
        case .avatar3:
            TokenSpec(
                source: .fixed(Shade(BrandColor.deep, 0x2F7D64, BrandColor.lightHighContrast, BrandColor.lightHighContrast)),
                role: .whiteTextFill, usage: "頭像底色(白字)")
        case .avatar4:
            TokenSpec(source: .fixed(Shade(0x6B4E8A, 0x7A5A9C, 0x4F3968, 0x4F3968)), role: .whiteTextFill, usage: "頭像底色(白字)")
        case .avatar5:
            TokenSpec(source: .fixed(Shade(0x8A4A5C, 0x9A5468, 0x663744, 0x663744)), role: .whiteTextFill, usage: "頭像底色(白字)")
        case .avatar6:
            TokenSpec(source: .fixed(Shade(0x4F5B66, 0x5D6975, 0x3A434C, 0x3A434C)), role: .whiteTextFill, usage: "頭像底色(白字);中性")

        case .secondaryText:
            // 淺色系統 `secondaryLabel` 在白底只有 3.4:1,所以淺色自訂;深色的值是約值。
            TokenSpec(
                source: .systemInDark(.secondaryLabel, Shade(0x636366, 0xEBEBF5, 0x48484A, 0xEBEBF5), elevated: .init(dark: 0xEBEBF5, darkHighContrast: 0xEBEBF5), opacity: Opacity(1, 0.6, 1, 0.7)),
                role: .text, on: [.page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceRaised], usage: "承載資訊的次要文字(舊介面)")
        case .destructiveText:
            TokenSpec(source: .fixed(Shade(0xD70015, 0xFF8A82, 0x9C0010, 0xFFD3CF)), role: .text, on: [.page, .surfaceCard], usage: "紅字按鈕(舊介面)")
        case .accentTint:
            TokenSpec(source: .alias(.accentText), role: .text, on: [.page, .surfaceChat, .surfaceCard, .surfaceList, .surfaceRaised], usage: "系統 tint:細的東西(文字、連結、勾勾、列圖示),淺色是深綠;與 Asset Catalog 的 AccentColor 同值")
        case .brandSolid:
            TokenSpec(
                source: .fixed(Shade(BrandColor.dark, BrandColor.dark, BrandColor.dark, BrandColor.dark)),
                role: .graphic, on: [.surfaceCard, .surfaceRaised], usage: "圖示的固定品牌綠,不隨外觀變")
        case .dataUsageWifi:
            TokenSpec(
                source: .fixed(Shade(BrandColor.dataUsageWifi, BrandColor.dark, BrandColor.lightHighContrast, BrandColor.darkHighContrast)),
                role: .graphic, on: chartBackgrounds, usage: "流量圖 Wi-Fi")
        case .dataUsageCellular:
            TokenSpec(
                source: .system(.green, approximation: Shade(0x34C759, 0x30D158, 0x008932, 0x4AD968), elevated: .init(dark: 0x30D158, darkHighContrast: 0x4AD968)),
                role: .graphic, on: chartBackgrounds, usage: "流量圖行動網路")
        case .usageTrack:
            TokenSpec(
                source: .system(
                    .tertiaryFill, approximation: Shade(0x767680, 0x767680, 0x767680, 0x767680),
                    elevated: .init(dark: 0x767680, darkHighContrast: 0x767680),
                    opacity: Opacity(0.12, 0.24, 0.2, 0.32)),
                role: .surface, on: usageBackgrounds, usage: "用量條與用量環的軌道(半透明)")

        case .syntaxKeyword:
            TokenSpec(source: .fixed(Shade(0xA3158F, 0xFF7AB2, 0x7A0B6B, 0xFFCEE2)), role: .text, on: codeBackgrounds, usage: "程式碼上色:關鍵字")
        case .syntaxString:
            TokenSpec(source: .fixed(Shade(0xB4281C, 0xFF8A7A, 0x8E1B10, 0xFFD1C9)), role: .text, on: codeBackgrounds, usage: "程式碼上色:字串")
        case .syntaxComment:
            TokenSpec(source: .fixed(Shade(0x636366, 0xA4A4AB, 0x48484A, 0xDBDBDF)), role: .text, on: codeBackgrounds, usage: "程式碼上色:註解")
        case .syntaxNumber:
            TokenSpec(source: .fixed(Shade(0x1C45C7, 0x8EA8FF, 0x0F2F96, 0xD1DBFF)), role: .text, on: codeBackgrounds, usage: "程式碼上色:數字")
        case .syntaxType:
            TokenSpec(source: .fixed(Shade(0x0B6B7A, 0x5DD8E8, 0x074A55, 0xA8EEF7)), role: .text, on: codeBackgrounds, usage: "程式碼上色:型別")
        case .syntaxFunction:
            TokenSpec(source: .fixed(Shade(0x2F5F00, 0x9BDB58, 0x204200, 0xC8F29B)), role: .text, on: codeBackgrounds, usage: "程式碼上色:函式")  // colorHex:exempt 語法色,不是品牌色
        case .syntaxAttribute:
            TokenSpec(source: .fixed(Shade(0x7C5200, 0xE6B450, 0x5A3B00, 0xF5D993)), role: .text, on: codeBackgrounds, usage: "程式碼上色:屬性")
        case .syntaxMeta:
            TokenSpec(source: .fixed(Shade(0x8A3F00, 0xFFA860, 0x662D00, 0xFFD3A8)), role: .text, on: codeBackgrounds, usage: "程式碼上色:meta")
        case .syntaxLiteral:
            TokenSpec(source: .fixed(Shade(0x6B2FC2, 0xC4A0FF, 0x4E1E96, 0xE4D4FF)), role: .text, on: codeBackgrounds, usage: "程式碼上色:常值")
        case .syntaxVariable:
            TokenSpec(source: .fixed(Shade(0x005F8F, 0x6FC3F5, 0x004468, 0xB6E1FA)), role: .text, on: codeBackgrounds, usage: "程式碼上色:變數")
        case .syntaxBuiltIn:
            TokenSpec(source: .fixed(Shade(0x9A1F5E, 0xFF8FC0, 0x75103F, 0xFFCEE2)), role: .text, on: codeBackgrounds, usage: "程式碼上色:內建")

        case .widgetAvatar1:
            TokenSpec(source: .fixed(Shade(0x8A5A48, 0x8A5A48, 0x6D4739, 0x6D4739)), role: .whiteTextFill, usage: "小工具頭像(Claude Code)")
        case .widgetAvatar2:
            TokenSpec(source: .fixed(Shade(0x4A5F86, 0x4A5F86, 0x3E5071, 0x3E5071)), role: .whiteTextFill, usage: "小工具頭像(Gemini、Antigravity)")
        case .widgetAvatar3:
            TokenSpec(source: .fixed(Shade(0x6A5884, 0x6A5884, 0x58496E, 0x58496E)), role: .whiteTextFill, usage: "小工具頭像(GitHub Copilot)")
        case .widgetAvatar4:
            TokenSpec(source: .fixed(Shade(0x6B6258, 0x6B6258, 0x554E46, 0x554E46)), role: .whiteTextFill, usage: "小工具頭像(Codex)")
        case .widgetAvatar5:
            TokenSpec(source: .fixed(Shade(0x8A4F66, 0x8A4F66, 0x6D3A4F, 0x6D3A4F)), role: .whiteTextFill, usage: "小工具頭像(opencode)")
        case .widgetAvatar6:
            TokenSpec(source: .fixed(Shade(0x5A5A5F, 0x5A5A5F, 0x505055, 0x505055)), role: .whiteTextFill, usage: "小工具頭像(中性)")
        }
    }
}
