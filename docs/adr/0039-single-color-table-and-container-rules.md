# ADR-0039:顏色收成單一表格,底色由容器決定

日期:2026-12-24
狀態:已決定(spec #1556,第 1–5 階段)。取代各處自訂色型別;色彩方向仍依 [ADR-0011](0011-emerald-accent-and-color-reduction.md)。

## 背景

色值散在多個型別、字串鍵與畫面裡:同一個用途有好幾份值,改一個顏色要找很多處,漏改了編譯與測試都不會發現;小工具另有一套;底色由畫面自己挑,同一種卡片放在不同容器上會分不出來。

## 決策

1. **單一表格**:`PurrdrDesign` 的 `TokenTable.swift` 是唯一的色值來源,一個用途一個 `Token`,每個 token 寫清楚四種外觀的值、elevated、角色與出現在哪些底。`Token`、色值與表格是 internal。對比、分得出來與匯出的設計資料(`docs/design/`)都由這張表推出。
2. **單一解析處**:深淺、增加對比、elevated、不透明度與系統色只在 `Resolution.swift` 決定。畫面不讀某一種外觀的欄位、不帶備援色。
3. **畫面只挑角色**:公開的是型別化的 `PaletteColor`(app、小工具、即時動態共用)與元件修飾(`card`、`listRow`、`field`、`bubble`…)。打錯名稱編不過。
4. **容器決定底色**:底色 token 不在 `PaletteColor`。畫面只說「這是什麼」,顏色由「所在容器 × 元件」的規則表(`SurfaceRules.swift`)決定;每個呈現根都要宣告容器。
5. **守門**:`PaletteColorUsageTests` 掃整個 `src/`(`PurrdrDesign` 除外),擋系統色名、色碼與舊色彩型別;`RemainingColorTests` 擋疊不透明度;`RetiredColorNamesTests` 擋舊型別復活;`DesignBoundaryTests` 守 internal 邊界;iOS `TokenOverrideTests` 以假值證明每個取色入口都真的讀表格。例外要寫原因,用不到就紅。

範圍外:終端機 ANSI 配色(`TerminalColorScheme`)與 Mermaid 圖裡使用者寫的顏色,它們是資料,不是 app 的介面色。

## 否決的做法

- **字串鍵取色**(`color("ink")`):打錯只有執行時才知道。搬移期間的暫時出口,第 5 階段刪除。
- **用 `@_spi` 或拆成兩個 target 讓少數檔案拿到原始色值**:單一 target 加 internal 就夠,多一層只是多一個出口。
- **畫面自己挑底色 token**:放到別的容器上就分不出來,而且沒有辦法全面測。
- **Asset Catalog 當來源**:表達不了角色、出現在哪些底與規則,也無法在 `swift test` 驗對比。只保留系統 tint 要用的 `AccentColor`,由測試比對表格。
- **搬移期間的色值基準檔長期保留**:它只用來證明搬移前後逐一相同;搬完後改色是刻意的事,由對比測試與匯出檔比對守,不需要第二份色值。

## 後果

- 換色值只改表格一處(品牌色另有不能引用程式的檔案,由測試比對)。
- 新角色要過編譯器的窮舉 `switch`;新容器要補滿規則表,`SurfaceRuleTests` 自動檢查全部組合。
- 守門是原始碼掃描,刻意繞過(例如自己用 CoreGraphics 的灰階 API)擋不到,靠 review。
