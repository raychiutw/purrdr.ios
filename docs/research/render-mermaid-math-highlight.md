# 聊天內的 Mermaid、數學與程式碼上色：套件與畫法(#767 原型研究)

日期:2026-12-01。範圍：總 spec #752 的 user story 7–10、14,ADR-0014「更新(2026-12-01)」與 ADR-0021。
原型(可丟):分支 `prototype/767-render-libs` 的 `prototypes/767-render-libs/`(`bash fetch-libs.sh && bun jsc-probe.mjs`)。

## 結論

| 問題 | 結論 | 信心 |
|------|------|------|
| pele 能否在 JavaScriptCore 執行 | 能。不需要 DOM,`render()` 同步回傳 SVG 字串與寬高;文字寬度可由 app 傳入 measurer 回呼 | 已在 JSC(Bun)驗證，未在 iOS `JSContext` 驗證 |
| SVG 怎麼畫 | 系統沒有公開的 SVG 繪製 API(只有 WebKit)。pele 輸出的元素很少，建議自製小型 SVG 子集 → Core Graphics 繪製;含 `foreignObject`(數學標籤)時退回 WebKit 快照 | 推論，需 Mac 驗證 |
| iOS 27 系統數學排版 | 不夠用：沒有任何 LaTeX／數學的文字 API。唯一的系統排版是 WebKit 的 MathML Core,只能在 web view 裡，不能嵌進 `UITextView` 的文字流 | 已查文件 |
| 上色套件 | highlight.js 11.12.0(BSD-3-Clause)的 common 版本，36 種語言,129 KB(gzip 43 KB),在 JSC 跑;自己把 span 轉成範圍套屬性，不用 HTML 匯入 | 已在 JSC 驗證 |
| 系統元件優先 | 上色與數學都沒有系統元件;Mermaid 的版面由 pele 算，繪製是 ADR-0014 允許的「沒有系統元件的圖表畫法」;數學走 SwiftMath(原生 Core Text)或 WebKit MathML,見下 | — |

## 1. pele(Mermaid)

**pele 是什麼**:Obsidian(kepano)的 Mermaid 渲染器，以 TypeScript 寫成，輸出可用 CSS 變數換色的 SVG;不是 Rust。MIT 授權，最新版 1.13.0(2026-10-31)。
來源:<https://github.com/obsidianmd/pele>(README、LICENSE)、npm `pele@1.13.0` 的 `package.json`。GitHub API 的授權欄顯示 `NOASSERTION`,但 repo 與套件內的 LICENSE 全文是 MIT;README 另註明 `tests/compat` 的 spec 與 grammar 來自 Mermaid(也是 MIT)。

**大小**(下載 tarball 後實量):`dist/pele.global.js` 733,670 bytes,gzip -9 後 274,703 bytes;npm unpacked 2.4 MB。可從 `pele/core` 加個別圖表類型縮小(README),原型未量。

**在 JSC 上跑**(原型 `jsc-probe.mjs`):
- 引擎：Bun 1.4.4 內建的 JavaScriptCore。把 `window`、`document`、`OffscreenCanvas`、`navigator`、`process`、`setTimeout` 等 20 個非 ECMAScript 全域以同名參數遮成 `undefined`,模擬 iOS `JSContext`。
- 套件原始碼只有 `measurer`、`mount()`、`zoom` 碰 DOM:`Ow()` 先找 `OffscreenCanvas`,再找 `document`,都沒有就回 `null`,改用內建字寬表 `metricsMeasurer`(`dist/text/measurer.d.ts`)。`render()` 不碰 DOM。
- 9 種圖(flowchart、sequence、class、state、er、gantt、pie、mindmap、xychart,含中文標籤)全部成功。
- 時間(JIT 關閉，比照 iOS 的 `JSContext`):載入 30–70 ms;每張圖第一次 2–12 ms(預設字寬表)或 0.1–1 ms(app 的 measurer),之後每張 0.1–1 ms。`BUN_JSC_useJIT=0` 確實生效：同一個迴圈有 JIT 140 ms、關閉後 392 ms。
- 傳入 `measurer: { width(text, size, style) }` 時，每個標籤呼叫一次(flowchart 7 次、gantt 14 次)。iOS 上改為 Swift 區塊，以 Core Text 量字寬，圖的寬高就和實際字型一致。

**對列表的意義**:`render()` 同步回傳 `width`／`height`,可在排版前算出列高(ADR-0014「能事先算的高度先算」),不必等圖畫完才換高度。

**SVG 怎麼畫**:
- 系統沒有公開 API 能畫任意 SVG 資料(UIKit 只支援 asset catalog 裡的向量圖)。WebKit 可以畫，但每張圖一個 web view 對列表太重，而且是非同步。
- pele 原始碼會產生的元素只有 `svg g path rect circle ellipse polygon text tspan a image linearGradient foreignObject title desc`(grep `dist/pele.global.js`);9 張樣本實際只用到 `g path rect circle polygon text tspan`,變形只有 `translate`,沒有 `<style>`、沒有 `<marker>`(箭頭是 path)。
- 顏色是 `var(--_x)` → `var(--pele-xxx, 預設值)` 兩層 CSS 變數，寫在屬性與根元素的 `style` 上。app 可在繪製前把變數換成自己的淺色／深色色票。
- **建議**:自製「pele 子集」SVG → Core Graphics 繪製器(path data 解析 + 上述元素 + 變數代換)。這是 ADR-0014 允許的自製範圍;字用 Core Text 畫，與 measurer 同一套字型。`image` 與 `a` 以 `images: false`、`links: false` 關掉(pele `SECURITY.md` 建議處理不可信內容時這樣做)。
- 退路:SwiftDraw(Zlib 授權，<https://github.com/swhitty/SwiftDraw>)能把 SVG 轉成 Core Graphics,但不支援 CSS 變數，要先代換;含 `foreignObject` 的圖退回 WebKit 快照(與 ADR-0021 的預覽同樣隔離)。
- 安全:`SECURITY.md` 說 pele 會跳脫文字、過濾連結與樣式、限制輸入與輸出大小，要設時間上限得在可中止的 worker 裡跑。iOS 上以專用的 `JSVirtualMachine` 放在背景序列佇列執行;能不能在逾時時中止，要在 Mac 上驗證。

## 2. 數學

**系統 API**(查文件，SDK 標頭未比對):
- `AttributedString.MarkdownParsingOptions` 只有 5 個成員，沒有數學;`PresentationIntent.Kind`、`InlinePresentationIntent` 沒有 math。<https://developer.apple.com/documentation/foundation/attributedstring/markdownparsingoptions>、<https://developer.apple.com/documentation/foundation/presentationintent/kind>
- iOS 27 release notes 的 TextKit 只有「UIKit 可用 `NSTextTable`」,全文沒有 math／LaTeX。<https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes>
- WWDC26 session 370(TextKit)的新內容是 viewport rendering surface 與附件重用，沒有數學。<https://developer.apple.com/videos/play/wwdc2026/370/>
- 備忘錄的數學筆記沒有開放 API(未找到一手來源)。
- 唯一的系統數學排版是 WebKit MathML;Safari 27 release notes 有一整段與 MathML Core 對齊的修正。<https://developer.apple.com/documentation/safari-release-notes/safari-27-release-notes>

**結論**:iOS 27 系統數學排版不夠用於聊天文字：只能在 web view 裡排，不能放進 `UITextView` 的文字流，高度要等 web view 排完才知道。

**LaTeX → MathML 的 JS 套件**(都在 JSC 上驗過，可給 WebKit 或 HTML 預覽用):
| 套件 | 授權 | min.js | gzip | 每式時間(無 JIT) |
|------|------|--------|------|------------------|
| Temml 0.14.0 | MIT | 167,881 B | 49,566 B | 0.1–0.5 ms |
| KaTeX 0.19.1(`output: 'mathml'`) | MIT | 273,081 B | 76,053 B | 0.1–0.5 ms;HTML 輸出另需 1.2 MB 字型 |

**建議**:聊天內的行內與獨立數學式用 **SwiftMath**(MIT,<https://github.com/mgriebling/SwiftMath>,iosMath 的 Swift 移植，用 Core Text 與 OpenType MATH 字型原生排版，可同步算出大小、轉成 `NSTextAttachment`)。解析失敗就顯示原始碼與原因(story 14)。WebKit MathML(Temml 轉換)只留給 HTML 預覽。
- SwiftMath 的代價：套件資源 `mathFonts.bundle` 帶了 12 個字型，合計約 6.0 MB(最大 Garamond-Math 824 KB、latinmodern-math 734 KB);SwiftPM 會整包帶進 app,要只留一個字型得 fork 或自己複製原始碼。Swift 原始碼約 540 KB。最新 tag 1.7.3,repo 2026-11-30 仍有 commit。
- 未驗證：SwiftMath 支援的 LaTeX 範圍(`align`、`cases` 等)、VoiceOver 朗讀(附件需要自己給 accessibility label,可用原始 LaTeX)、跨段選取時附件如何複製。

## 3. 程式碼上色

**系統 API**:沒有。`PresentationIntent.Kind.codeBlock(languageHint:)` 只帶語言提示，不上色。<https://developer.apple.com/documentation/foundation/presentationintent/kind/codeblock(languagehint:)>

| 套件 | 授權 | 大小(實量) | 在 JSContext | 備註 |
|------|------|-------------|--------------|------|
| highlight.js 11.12.0 common(`@highlightjs/cdn-assets`) | BSD-3-Clause | 129,254 B,gzip 43,396 B,36 種語言 | 可，載入 15 ms,Swift 範例 0.5 ms | 自動偵測 4–10 ms;語言資料夾共 193 種，可另載 |
| Prism 1.30.0 | MIT | `prism.js` 58,240 B,gzip 17,381 B | 可，0.2–1 ms | 預設只含 markup/css/clike/javascript,其他要加 component(共 597 檔) |
| HighlightSwift 1.2.0 | MIT(內含 highlight.js BSD-3) | 內含全語言 `highlight.min.js` 327,381 B | 用 `JSContext` | 以 `NSAttributedString` 的 HTML 匯入轉換，標 `@MainActor`,不適合列表 |
| Shiki 4.6.0 | MIT | `@shikijs/langs` 8.65 MB、`themes` 1.48 MB(unpacked) | oniguruma 是 Wasm,iOS 的 `JSContext` 沒有 JIT 也就沒有 Wasm | 太大;純 JS regex 引擎可行但未試 |
| Splash | MIT | — | 原生 | 只支援 Swift,2024-05 後沒有更新 |

iOS `JSContext` 沒有 JIT、不能跑 Wasm:WebKit 工程師在 <https://bugs.webkit.org/show_bug.cgi?id=265151> 說明並以 WONTFIX 結案。

**建議**:highlight.js common 版本，放在與 pele 共用的背景 `JSContext`。不用 HTML 匯入：原型把 hljs 輸出的 `<span class="hljs-...">` 轉成 `(scope, 位置, 長度)`,還原的純文字與原始碼完全相同(`plainMatchesSource: true`,17 個範圍)。Swift 端依 scope 對應語意色套 `NSAttributedString` 屬性，深淺色跟著系統色。

## 原型說明與與 iOS 的差異

- Windows 沒有 JavaScriptCore framework。原型用 Bun(同一個 JSC 引擎),以 `BUN_JSC_useJIT=0` 關掉 JIT。差異:Bun 是桌機 x64,iPhone 是 ARM;iOS `JSContext` 的全域物件比 Bun 少(原型以參數遮蔽補上);記憶體與時間只能當相對值。
- WSL 裡的 `jsc` 殼層(libjavascriptcoregtk)這次 WSL 逾時，沒有跑成。

## 需要在 Mac／iOS 上驗證

1. 在 iOS 27 模擬器與實機以 `JSContext` 載入 pele／highlight.js,量載入與每張圖時間、記憶體;Swift measurer 區塊在背景佇列呼叫的成本。
2. 逾時中止:`JSContext` 跑太久時能否中止(或改用獨立 `JSVirtualMachine` 丟棄)。
3. 自製 SVG 子集繪製器與 WebKit 對同一張圖的像素比較，以及深色模式代換。
4. SwiftMath 的 LaTeX 覆蓋率、與 `UITextView` 跨段選取／「拷貝為 Markdown」的互動、VoiceOver。
5. iOS 27 SDK 標頭與 API diff 確認沒有未寫進文件的 math／highlight 符號。
6. `JSContext` 內 `WebAssembly` 確實不可用(預期失敗)。
