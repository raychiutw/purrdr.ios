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
        /// 流量圖:grouped 頁面、卡片與清單列。
        let chartBackgrounds: [Token] = [.page, .surfaceCard, .surfaceList]
        let white = Shade(0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0xFFFFFF)
        /// 品牌綠的四值(圖形與控制項著色)。
        let brand = Shade(BrandColor.light, BrandColor.dark, BrandColor.lightHighContrast, BrandColor.darkHighContrast)

        /// 灰底上的淡字(深色比 `ink-secondary` 亮一階)。
        let dimmedInk = Shade(0x636366, 0xA4A4AB, 0x48484A, 0xDBDBDF)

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
                on: [.page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceInset, .surfaceRaised, .bubbleAgent, .capsuleWash, .searchHighlight, .diffAddedWash, .diffRemovedWash],
                usage: "主要文字")
        case .inkSecondary:
            TokenSpec(
                source: .fixed(Shade(0x636366, 0x8D8D93, 0x48484A, 0xC7C7CC), elevated: .init(dark: 0x929298, darkHighContrast: 0xC7C7CC)),
                role: .text,
                on: [.page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceRaised, .disabledFill, .diffAddedWash, .diffRemovedWash],
                usage: "次要文字(副標、時間、狀態);停用按鈕的字")
        case .accent:
            // 淺色是 App 綠配黑字(增加對比也不變深);深色配白字,所以用同色系較深的綠,增加對比再更深。
            TokenSpec(
                source: .fixed(Shade(BrandColor.light, BrandColor.darkFill, BrandColor.light, BrandColor.lightHighContrast)),
                role: .surface, usage: "所有綠底填色:淺色是 App 綠,深色是同色系較深的綠")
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
                role: .text, on: statusBackgrounds + [.destructiveWash], usage: "破壞性動作與錯誤文字")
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

        case .switchOn:
            // 白色滑鈕:深色增加對比的 App 綠是淡薄荷,所以開關自己用與該模式使用者泡泡同值的深綠(#1564)。
            TokenSpec(
                source: .fixed(Shade(BrandColor.light, BrandColor.dark, BrandColor.lightHighContrast, BrandColor.lightHighContrast)),
                role: .surface, usage: "開關開啟時的底色(白色滑鈕)")
        case .tabSelected:
            // 圖示與小字,不是綠底:深色不跟著 `accent` 加深(使用者 2026-12-23 決定維持 App 綠)。
            TokenSpec(source: .fixed(brand), role: .graphic, on: [.page, .surfaceChat], usage: "底部分頁列的選取色")
        case .dataUsageWifi:
            TokenSpec(
                source: .fixed(Shade(0x3A5687, 0x6181B7, 0x2B4166, 0x96ABCF)),
                role: .graphic, on: chartBackgrounds, usage: "流量圖 Wi-Fi 與送出(Agent 頭像藍的色相,#1613)")
        case .dataUsageCellular:
            TokenSpec(source: .alias(.accentText), role: .graphic, on: chartBackgrounds, usage: "流量圖行動網路、總計與收到(#1613)")
        case .dataUsageOther:
            TokenSpec(source: .alias(.statusIdle), role: .graphic, on: chartBackgrounds, usage: "流量圖「其他」(中性灰)")
        case .usageTrack:
            TokenSpec(
                source: .system(
                    .tertiaryFill, approximation: Shade(0x767680, 0x767680, 0x767680, 0x767680),
                    elevated: .init(dark: 0x767680, darkHighContrast: 0x767680),
                    opacity: Opacity(0.12, 0.24, 0.2, 0.32)),
                role: .surface, on: usageBackgrounds, usage: "用量條與用量環的軌道(半透明)")
        case .accentWash:
            TokenSpec(source: .faded(.accentText, Opacity(0.1, 0.1, 0.1, 0.1)), role: .surface, usage: "淡綠底(膠囊、卡片選取)")
        case .accentWashStrong:
            TokenSpec(source: .faded(.accentText, Opacity(0.16, 0.16, 0.16, 0.16)), role: .surface, usage: "圖示的淡綠圓底")
        case .searchHighlight:
            TokenSpec(source: .faded(.accentText, Opacity(0.18, 0.18, 0.18, 0.18)), role: .surface,
                over: [.page, .surfaceChat, .surfaceList, .surfaceSelected], usage: "搜尋命中的高亮")
        case .needsYouWash:
            TokenSpec(source: .faded(.statusNeedsYou, Opacity(0.25, 0.25, 0.25, 0.25)), role: .surface, usage: "列上「剛剛」標籤的底")
        case .pressedWash:
            TokenSpec(source: .faded(.ink, Opacity(0.08, 0.08, 0.08, 0.08)), role: .surface, usage: "按下時疊上的淡色")
        case .usageTrackInk:
            TokenSpec(source: .faded(.ink, Opacity(0.1, 0.1, 0.1, 0.1)), role: .decorative, usage: "用量面板圓環的軌道")
        case .mediaBackdrop:
            TokenSpec(source: .fixed(Shade(0x000000, 0x000000, 0x000000, 0x000000)), role: .surface, usage: "圖片檢視器的黑底,不隨外觀變")
        case .onMedia:
            TokenSpec(source: .fixed(white), role: .text, on: [.mediaBackdrop], usage: "黑底上的白色字與控制項")
        case .onMediaSecondary:
            TokenSpec(source: .fixed(white, opacity: Opacity(0.7, 0.7, 0.7, 0.7)), role: .text, on: [.mediaBackdrop], usage: "黑底上的次要字(頁數)")
        case .onMediaCaption:
            TokenSpec(source: .fixed(white, opacity: Opacity(0.8, 0.8, 0.8, 0.8)), role: .text, on: [.mediaBackdrop], usage: "黑底上的圖片說明")
        case .onMediaDim:
            TokenSpec(source: .fixed(white, opacity: Opacity(0.3, 0.3, 0.3, 0.3)), role: .decorative, usage: "黑底上沒選到的分頁圓點")
        case .photoMark:
            // 壓在照片與影片縮圖上的記號的中性深底:白邊與白色符號在任何照片上 ≥ 3:1(`ControlFillTests`)。
            TokenSpec(source: .faded(.avatar6, Opacity(0.75, 0.75, 0.75, 0.75)), role: .surface, usage: "照片上記號的深底")
        case .paper:
            TokenSpec(source: .fixed(white), role: .surface, usage: "PDF 頁面縮圖的紙,不隨外觀變")
        case .onFill:
            // 對比由白字底那一邊(`whiteTextFill`)驗。
            TokenSpec(source: .fixed(white), role: .decorative, usage: "白字底(徽章、頭像)上的字")
        case .avatarDotRing:
            TokenSpec(
                source: .fixed(Shade(0x808080, 0x808080, 0x808080, 0x808080), opacity: Opacity(0.35, 0.35, 0.35, 0.35)),
                role: .decorative, usage: "小工具頭像狀態點的外圈")
        case .swipeNeutral:
            TokenSpec(
                source: .system(.systemGray, approximation: Shade(0x8E8E93, 0x8E8E93, 0x6C6C70, 0xAEAEB2), elevated: .init(dark: 0x8E8E93, darkHighContrast: 0xAEAEB2)),
                role: .surface, usage: "左滑中性動作的底")
        case .terminalKey:
            TokenSpec(
                source: .system(.tertiarySystemGroupedBackground, approximation: Shade(0xF2F2F7, 0x2C2C2E, 0xEBEBF0, 0x363638), elevated: .init(dark: 0x3A3A3C, darkHighContrast: 0x444446)),
                role: .surface, usage: "終端機按鍵")
        case .terminalKeyPressed:
            TokenSpec(
                source: .system(.systemGray4, approximation: Shade(0xD1D1D6, 0x3A3A3C, 0xBCBCC0, 0x444446), elevated: .init(dark: 0x3A3A3C, darkHighContrast: 0x444446)),
                role: .surface, usage: "終端機按鍵(按下)")
        case .terminalKeyLocked:
            TokenSpec(
                source: .system(.systemGray3, approximation: Shade(0xC7C7CC, 0x48484A, 0xAEAEB2, 0x545456), elevated: .init(dark: 0x48484A, darkHighContrast: 0x545456)),
                role: .surface, usage: "終端機按鍵(鎖定)")
        case .terminalKeyLockedPressed:
            TokenSpec(
                source: .system(.systemGray2, approximation: Shade(0xAEAEB2, 0x636366, 0x8E8E93, 0x7C7C80), elevated: .init(dark: 0x636366, darkHighContrast: 0x7C7C80)),
                role: .surface, usage: "終端機按鍵(鎖定且按下)")
        case .terminalKeyInkDimmed:
            TokenSpec(
                source: .fixed(dimmedInk),
                role: .text, on: [.terminalKey], usage: "終端機停用按鍵的字")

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

        case .inkPlaceholder:
            TokenSpec(source: .fixed(dimmedInk), role: .text, on: [.capsuleWash], usage: "膠囊形搜尋框的提示字")
        case .capsuleWash:
            // 白色疊在實際底上;淺色增加對比是不透明白,靠邊框分辨形狀。
            TokenSpec(
                source: .fixed(white, opacity: Opacity(0.75, 0.08, 1, 0.1)),
                role: .surface, over: [.surfaceList, .surfaceChat, .page, .surfaceRaised],
                usage: "膠囊按鈕與搜尋框的半透明底(上面的字用 `ink` 或 `ink-placeholder`,不用 `ink-secondary`)")
        case .destructiveWash:
            // 增加對比時更淡,字才到得了 7:1;形狀靠邊框。
            TokenSpec(
                source: .faded(.destructive, Opacity(0.075, 0.15, 0.02, 0.08)),
                role: .surface, over: [.page, .surfaceChat, .surfaceCard, .surfaceRaised],
                usage: "破壞性按鈕的淡紅底(上面的字用 `destructive`)")
        case .diffAddedWash:
            TokenSpec(
                source: .fixed(
                    Shade(0x34966E, 0x34966E, 0x34966E, 0x34966E),
                    elevated: .init(dark: 0x226248, darkHighContrast: 0x24694D),
                    opacity: Opacity(0.15, 0.26, 0.2, 0.32)),
                role: .surface, over: [.surfaceChat],
                usage: "檔案差異的新增行底(上面的字用 `ink` 或 `ink-secondary`;要搭配 + − 或文字,不只靠顏色)")
        case .diffRemovedWash:
            TokenSpec(
                source: .fixed(
                    Shade(0xD70015, 0xFF5A50, 0xD70015, 0xFF5A50),
                    elevated: .init(dark: 0xBF443C, darkHighContrast: 0xCC4840),
                    opacity: Opacity(0.09, 0.2, 0.12, 0.26)),
                role: .surface, over: [.surfaceChat],
                usage: "檔案差異的刪除行底(上面的字用 `ink` 或 `ink-secondary`;要搭配 + − 或文字,不只靠顏色)")

        }
    }
}
