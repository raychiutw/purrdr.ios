# 頁面內容區的按鈕用 Liquid Glass 是不是 iOS 26／27 的慣例

> 研究日期：2026-12-04（所有出處取得日期皆為此日，以下不逐條重複）。
> 問題：`settings-ia-and-inline-buttons.md` 第 7 節的方案 2「Liquid Glass」（主要 `.glassProminent`、次要 `.glass`、破壞性 `.glass` 紅字、小工具鈕 `.glass .small`、空狀態 glassProminent／glass），用在**頁面內容區**（不是 navigation bar／toolbar），符不符合 iOS 26／27 的 Apple 慣例。
> 判斷標準：只看 Apple 一手來源（HIG、SwiftUI／UIKit 文件、WWDC 逐字稿、Apple 自家 app 的官方示範）。`DESIGN.md` 可以改，不當作反對理由。
> HIG 與 API 文件以 `developer.apple.com/tutorials/data/...json` 取得全文；WWDC 逐字稿取自 session 頁面，時間碼是逐字稿的 `data-start`。
> 標記：【文件】Apple 一手文件或逐字稿；【現況】repo 現況；【推論】由一手事實推出，不是 Apple 原文；【未查得】查不到一手依據。

---

## 結論

1. **方案 2 整套用在內容區，不是 iOS 26／27 的慣例，而且與 Apple 的明文相反。** HIG〈Materials〉寫「Don’t use Liquid Glass in the content layer」，例外只有滑桿、開關這類「按住時才變玻璃」的控制，按鈕不在例外之列（G-1）。WWDC25〈Meet Liquid Glass〉說玻璃「best reserved for the navigation layer that floats above the content」（W-1）。WWDC26 SwiftUI Group Lab 裡，Apple 工程師談到在按鈕上用玻璃時說「in general, we would encourage people to not use Liquid Glass inside the content area」「Often the simpler design is actually better in the content area」（W-6）。【文件】
2. **iOS 27 沒有改這條規則。** HIG 2026 年的更新（What’s new，2026-06-08 到 2026-11-06）沒有動〈Buttons〉〈Materials〉〈Color〉；〈Materials〉最後更新是 2025-09-09，〈Buttons〉是 2025-12-16（G-6）。iOS 27 只調了玻璃的擴散、深色邊緣和「ultra clear 到 fully tinted」滑桿，`.glass`／`.glassProminent` 仍是 iOS 26.0 的 API，沒有新的成員（A-1、W-7）。WWDC26 唯一新的說法是上面那段 Group Lab，方向是**更明確地不建議**在內容區用玻璃。【文件】
3. **方案 2 符合 Apple 慣例的部分**：按鈕的**層級**本身——一頁只有一、兩顆 prominent（HIG Buttons）、用樣式而不是尺寸區分主次並保持同尺寸、主要用 accent 色、破壞性用系統紅、按鈕內顯示 activity indicator、capsule 形狀（iOS 26 起 bordered 按鈕本來就是 capsule）（G-2、W-4）。另外，**浮在內容上方**的動作（底部固定動作列、浮動按鈕、疊在照片或影片上的控制）用 `.glassProminent`／`.glass` 是 Apple 示範過的用法：Maps 的浮動控制、Landmarks 疊在內容上的徽章切換鈕、FaceTime 通話畫面的綠色 glassProminent 鈕（W-5、W-6、A-4）。【文件】
4. **方案 2 違反 Apple 慣例的部分**：清單／表單列裡、卡片裡、空狀態裡的主要與次要按鈕；`.glass .small` 的拷貝、分享小工具鈕；獨立畫面裡內嵌在內容中的破壞性 `.glass` 紅字。這些按鈕都在內容層，後面沒有內容捲過，HIG 與 WWDC26 Group Lab 都不建議用玻璃（G-1、W-6）。在 sheet 裡（半高 sheet 本身就是玻璃）再放玻璃按鈕，還會違反「avoid glass on glass」（W-2）。【文件】
5. **可行的折衷（建議）**：**按位置選樣式，不按層級選。** 內容區沿用方案 1：主要 `.borderedProminent`（或現有的 filled capsule）、次要 `.bordered`、第三無框文字、破壞性紅字列；**浮在內容上的控制**改用方案 2：底部 `safeAreaBar` 動作列的主要鈕用 `.glassProminent`、次要用 `.glass`，浮動按鈕與疊在媒體上的控制用 `.glass`。這兩組在層級規則上完全一致，只差材質；SwiftUI 文件說 `glassProminent`「is similar to the borderedProminent style」，兩者外觀差異本來就小（A-1）。【推論】
6. **Apple 自家 app 的頁內按鈕實際是玻璃還是 filled／bordered**：查不到 Apple 官方逐項說明（App Store「取得」、Music、Fitness、Wallet、設定、健康都沒有一手文件寫出按鈕樣式）。唯一有一手口述的是 FaceTime 的綠色 glassProminent 鈕，它是浮在視訊上的通話控制，不是內容層按鈕。【未查得】
7. 若使用者仍決定在內容區全面用玻璃，那是**刻意偏離** HIG，不是跟隨慣例；要接受「玻璃後面沒有內容可折射，看起來就是一顆灰色膠囊」（W-6 原話：「There’s nothing for it to refract. It’s just static.」）與「半高 sheet 內 glass on glass」的代價。【推論】

---

## 1. HIG（一手）

| 代號 | 頁面（最後更新） | 原文 |
|---|---|---|
| G-1 | [Materials](https://developer.apple.com/design/human-interface-guidelines/materials)（2025-09-09） | 「Liquid Glass forms a distinct functional layer for controls and navigation elements — like tab bars and sidebars — that floats above the content layer」；「**Don’t use Liquid Glass in the content layer.** Liquid Glass works best when it provides a clear distinction between interactive elements and content, and including it in the content layer can result in unnecessary complexity and a confusing visual hierarchy. Instead, use Standard materials for elements in the content layer, such as app backgrounds. An exception to this is for controls in the content layer with a transient interactive element like Sliders and Toggles; in these cases, the element takes on a Liquid Glass appearance to emphasize its interactivity when a person activates it.」；「Use Liquid Glass effects sparingly … Limit these effects to the most important functional elements in your app.」 |
| G-2 | [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)（2025-12-16「Updated guidance for Liquid Glass」） | 「use a button that has a prominent visual style for the most likely action in a view … Keep the number of prominent buttons to one or two per view.」；「Use style — not size — to visually distinguish the preferred choice」；「a primary button uses an app’s accent color, whereas a destructive button uses the system red color」；「Avoid applying a similar color to button labels and content layer backgrounds … see Liquid Glass color.」。**全頁沒有一句說內容裡的按鈕要用或可用 Liquid Glass**；iOS 段只有 activity indicator 一條。 |
| G-3 | [Color › Liquid Glass color](https://developer.apple.com/design/human-interface-guidelines/color)（2025-12-16） | 「You can apply color to some Liquid Glass elements … This is useful for drawing emphasis to a specific control, like a primary call to action, and is the approach the system uses for prominent button styling.」；「Refrain from adding color to the background of multiple controls.」；「If you want to imbue color … consider moving it into the content layer」（Branding 2026-09-09 同義） |
| G-4 | [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) | 「Differentiate controls from content. Take advantage of the Liquid Glass material … to provide a distinct appearance for your controls. Instead of applying a solid or semi-opaque background color beneath controls, use a scroll edge effect」；「display no more than three buttons that contain glyphs — or two buttons that contain text — in a row」 |
| G-5 | [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)（2025-12-16） | 「If you place these buttons above scrolling content, the buttons always remain visible, as the content scrolls under them.」 |
| G-6 | [What’s new](https://developer.apple.com/design/whats-new/) | 2026 年的 HIG 更新：Sheets（03-24，按鈕位置：Cancel 在頂列前緣、Done 在後緣）、Design principles、Siri、Snippets、App Shortcuts、Menus、Sidebars、Scroll views、App icons、Search、Tab bars、Generative AI、Apple Pay、Wallet（06-08）、iPhone Duo、Layout、Branding、SharePlay、In-App Purchase（09）、Widgets、Live Activities、macOS 觸控、App icons（10）。**沒有 Buttons、Materials、Color 的更新。** |

- 「內容層」的定義：WWDC26〈Communicate your brand identity on iOS〉：「Think of your app as two distinct layers: the UI layer, which serves as the global navigation, and the content layer, which sits beneath these controls and contains all the features that make your app unique.」（[251](https://developer.apple.com/videos/play/wwdc2026/251/)；同場約 9:42 另說「our recommendation is to move color into the content area of your app … Liquid Glass controls sit above the content layer」）。依此定義，List／Form 裡的按鈕、卡片、空狀態都屬內容層。【文件】
- HIG〈Sheets〉2026-03-24 的更新只談 Cancel／Done／Back 在頂部 toolbar 的位置，沒有談 sheet 內容裡的按鈕材質。【文件】

## 2. SwiftUI／UIKit API 文件（一手）

| 代號 | API | 文件說法 |
|---|---|---|
| A-1 | [`PrimitiveButtonStyle.glass`](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass)、[`.glassProminent`](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glassprominent)、[`GlassButtonStyle`](https://developer.apple.com/documentation/swiftui/glassbuttonstyle)、[`GlassProminentButtonStyle`](https://developer.apple.com/documentation/swiftui/glassprominentbuttonstyle) | 「applies a Liquid Glass effect based on the button’s context」；glassProminent「This style is similar to the borderedProminent style」。可用版本 iOS 26.0，**iOS 27 沒有新成員**，文件**沒有寫使用情境或放置位置**。 |
| A-2 | [`glassEffect(_:in:)`](https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:))、[Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) | 預設 `regular` 變體＋`Capsule`；「Assign a tint color to suggest prominence」；多個玻璃用 `GlassEffectContainer`。同樣沒有放置規範。 |
| A-3 | [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) › Controls | 「Leverage new button styles. Instead of creating buttons with custom Liquid Glass effects, you can adopt the look and feel of the material with minimal code by using one of the following button style APIs」；「avoid overcrowding or layering Liquid Glass elements on top of each other」；「Avoid overusing Liquid Glass effects … Limit these effects to the most important functional elements」；Navigation 段：「Liquid Glass applies to the topmost layer of the interface」。 |
| A-4 | [Landmarks: Displaying custom activity badges](https://developer.apple.com/documentation/swiftui/landmarks-displaying-custom-activity-badges) | 徽章與切換鈕以 `ZStack` 疊在其他 view 的右下角，切換鈕用 `.buttonStyle(.glass)`，與徽章放同一個 `GlassEffectContainer`。這是**浮在內容上**的控制。 |
| A-5 | [Landmarks: Applying a background extension effect](https://developer.apple.com/documentation/swiftui/landmarks-applying-a-background-extension-effect) | 精選大圖上疊標題與「Learn More」按鈕，文件把按鈕樣式省略成 `//...`，看不出是不是玻璃。【未查得】 |
| A-6 | UIKit [`UIButton.Configuration.glass()`](https://developer.apple.com/documentation/uikit/uibutton/configuration-swift.struct/glass())、[`prominentGlass()`](https://developer.apple.com/documentation/uikit/uibutton/configuration-swift.struct/prominentglass()) | 只有「Creates a configuration for a button that has a (prominent) Liquid Glass style」，iOS 26.0。 |
| A-7 | [`safeAreaBar(edge:alignment:spacing:content:)`](https://developer.apple.com/documentation/swiftui/view/safeareabar(edge:alignment:spacing:content:)) | 自訂 bar，會調整 safe area 並「extends the edge effect of any scroll views」——內容會從它底下捲過，屬控制層。 |

- 結論：API 文件**不規定**按鈕放哪，放置規範全在 HIG 與 session；「API 存在」不代表「內容裡也該用」。A-3 的「Leverage new button styles」是說「要玻璃按鈕時用樣式，不要自己疊 `glassEffect`」，不是說內容層按鈕都該換成玻璃。【推論】

## 3. WWDC 逐字稿（一手）

| 代號 | Session | 原文（時間碼） |
|---|---|---|
| W-1 | [WWDC25 219 Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/) | 「You may be tempted to use Liquid Glass everywhere but it is best reserved for the navigation layer that floats above the content of your app. Consider this tableview: making it Liquid Glass would make it compete with other elements and muddy the hierarchy. So keep it in the content layer instead」（約 13:07） |
| W-2 | 同上 | 「always avoid glass on glass. Stacking Liquid Glass elements on top of each other can quickly make the interface feel cluttered and confusing.」；「Tinting should only be used to bring emphasis to primary elements and actions in the UI … Avoid tinting all your elements … If you want to imbue color into your app, do it in the content layer instead.」（約 17:29）；「this View Bag button is a great example of when to use tinting, the red makes it stand out as the primary action」（約 17:40，外送 app 示範，按鈕所在層級從逐字稿看不出）。 |
| W-3 | [WWDC25 356 Get to know the new design system](https://developer.apple.com/videos/play/wwdc2025/356/) | 「Liquid Glass defines a new functional layer in the UI, floating above your content」；「Avoid placing screen-specific actions here [tab bar accessory] — a checkout button, for example, belongs with the content it supports.」（約 10:40）；「Elements using Liquid Glass require clear separation from content to maintain legibility.」（約 11:09） |
| W-4 | [WWDC25 323 Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/) | 「Bordered buttons now have a capsule shape by default」；「for your most important, prominent actions there is now support for extra large sized buttons. Last but not least, the new glass and glass prominent button styles bring Liquid Glass to any button in your app.」（約 15:38）；「Maps is a great example for this use-case with their custom glass controls that gracefully float above the map content.」（約 18:14）；tint「only use this to convey meaning and not just for visual effect」（約 19:07） |
| W-5 | [WWDC25 284 Build a UIKit app with the new design](https://developer.apple.com/videos/play/wwdc2025/284/) | 「two new glass appearances are available with UIButtonConfiguration. Use the .glass() configuration to get standard glass. And .prominentGlass() to get glass tinted with your app’s tint color.」（約 18:03）——只介紹 API，沒有談放置。 |
| W-6 | [WWDC26 8120 SwiftUI Group Lab](https://developer.apple.com/videos/play/wwdc2026/8120/) | 回答「在按鈕上用 glass effect」的提問：「When you put buttons in … toolbars, in the navigation bar … they’ll take on the appropriate glass appearance automatically. And so the glass effect is really for stuff that is not appearing in those locations. **And in general, we would encourage people to not use Liquid Glass inside the content area of the view** … Think of the glass control layer sort of hugging the content layer and the content layer underneath is flat. Because if there’s not any content scrolling underneath the glass, the glass effect really isn’t providing any benefit. There’s nothing for it to refract. It’s just static. … Often the simpler design is actually better in the content area.」（約 9:37–10:15）；接著：「I think FaceTime uses glass prominent where they’ve got that green button in there … This is the magic one.」（約 10:40）。Group Lab 是 Apple 工程師的現場問答，口語、非正式文件，但仍是 Apple 一手發言。 |
| W-7 | [WWDC26 102 Platforms State of the Union](https://developer.apple.com/videos/play/wwdc2026/102/)、[269 What’s new in SwiftUI](https://developer.apple.com/videos/play/wwdc2026/269/) | iOS 27 的玻璃變化：更能擴散背後內容、深色邊緣、更亮的反光、設定裡的 ultra clear↔fully tinted 滑桿；已採用的 app 不必重編；Xcode 27 移除舊設計 opt-out。269 只提到 macOS 也能把自訂玻璃設成 interactive。**兩場都沒有談內容區按鈕。** |
| W-8 | WWDC26 其他設計／UI 場次 | [250 Principles of great design](https://developer.apple.com/videos/play/wwdc2026/250/)、[278 Modernize your UIKit app](https://developer.apple.com/videos/play/wwdc2026/278/)、[8006 SwiftUI Group Lab](https://developer.apple.com/videos/play/wwdc2026/8006/)、[220 Refine accessibility for custom controls](https://developer.apple.com/videos/play/wwdc2026/220/)、[322 Compose advanced graphics effects](https://developer.apple.com/videos/play/wwdc2026/322/)、[290 Craft clear names](https://developer.apple.com/videos/play/wwdc2026/290/) 的逐字稿都沒有談玻璃按鈕放置（關鍵字「glass」0–1 次，且與按鈕無關）。 |

- WWDC26 沒有像 WWDC25 219／356 那樣專講 Liquid Glass 設計的新場次（2026 場次清單取自 [WWDC26 videos](https://developer.apple.com/videos/wwdc2026/)）。【文件】

## 4. Apple 自家 app

| App | 一手依據 | 判斷 |
|---|---|---|
| FaceTime | W-6：通話畫面的綠色按鈕是 glassProminent | 浮在視訊上的控制層，不是內容層按鈕。【文件】 |
| Maps | W-4：自訂玻璃控制浮在地圖上 | 控制層。【文件】 |
| Music | W-5：迷你播放器在 tab bar accessory | 控制層。【文件】 |
| App Store「取得」、Music 頁內按鈕、Fitness、Wallet、設定、健康 | 沒有找到 Apple 官方文件、session 或 newsroom 寫出這些頁內按鈕的樣式 | 【未查得】。依任務要求不以部落格或自行觀察截圖下結論。 |

## 5. 方案 2 逐項對照

| 方案 2 項目 | 放在哪 | 符不符合 Apple 慣例 | 依據 |
|---|---|---|---|
| 主要 `.glassProminent` capsule `.large` | 底部固定動作列（`safeAreaBar`）、浮動按鈕 | 符合 | G-1 控制層、A-7、W-4、W-6 |
| 同上 | List／Form 列、卡片、空狀態、頁面內文中 | 不符合 | G-1、W-1、W-6 |
| 次要 `.glass` capsule 同尺寸 | 同主要：浮動符合、內容裡不符合 | 依位置 | 同上；「同尺寸、用樣式區分」本身符合 G-2 |
| 第三：無框文字 | 任何位置 | 符合（不涉及玻璃） | G-2 |
| 破壞性（獨立畫面）`.glass` 紅字 | 內文中 | 不符合；紅色本身符合 | G-1、G-2 |
| 小工具鈕 `.glass .small`（拷貝、分享） | 內容裡的程式碼區塊、指令列旁 | 不符合；且同畫面多顆玻璃違反「sparingly」 | G-1、A-3 |
| 空狀態 glassProminent／glass | 內容區中央 | 不符合 | G-1、W-6 |
| sheet 內容裡的玻璃按鈕 | 半高 sheet（本身是玻璃） | 不符合（glass on glass） | W-2、A-3 |
| 進行中：按鈕內 `ProgressView`＋改字 | 任何位置 | 符合 | G-2 iOS 段 |

## 6. 建議的折衷與 DESIGN.md 改寫

### 6.1 規則（按位置選材質，層級規則不變）

| 層級 | 內容區（List／Form／卡片／空狀態／sheet 內容） | 控制層（底部 `safeAreaBar` 動作列、浮在內容上的按鈕、疊在媒體上的控制） |
|---|---|---|
| 主要 | `.borderedProminent` capsule `.large`（方案 1） | `.glassProminent` capsule `.large` |
| 次要 | `.bordered` 灰底、同尺寸 | `.glass` 同尺寸 |
| 第三 | 無框文字 | 無框文字（或 `.glass`） |
| 破壞性 | 紅字列；獨立畫面 `.bordered` 紅字 | `.glass` 紅字 |
| 小工具鈕 | `.bordered .small` | `.glass .small`（同組放進 `GlassEffectContainer`） |

- 若希望全 app 的主要動作「看起來都是玻璃」，做法是把關鍵頁的主要動作**移到底部 `safeAreaBar` 動作列**（內容從底下捲過，玻璃才有東西可折射），而不是把內容裡的按鈕換成玻璃。這和 HIG〈Layout〉「Differentiate controls from content」一致。【推論】
- 一頁 prominent 最多一、兩顆的規則跨兩層合計（G-2）。【推論】

### 6.2 DESIGN.md「Liquid Glass」一節的改寫（採折衷時）

- 第一條「只用在導覽層與控制層」的清單補上：「**頁面底部固定動作列（`safeAreaBar`）裡的動作鈕**：主要 `.glassProminent`、次要 `.glass`，capsule、`.large`」。【推論】
- 第二條「內容層不用玻璃」補上按鈕的明文：「內容層的按鈕（List／Form 列、卡片、空狀態、sheet 內容）用 `.borderedProminent`／`.bordered`／無框文字，不用 `.glass`／`.glassProminent`（WWDC26 SwiftUI Group Lab：『we would encourage people to not use Liquid Glass inside the content area』）」。【推論】
- 修正現有不一致：DESIGN.md:173 寫引導的拷貝鈕是 `.glass`，程式是 `.bordered`（`settings-ia-and-inline-buttons.md` 第 8 節已記錄）；依折衷規則，該鈕若在浮動的新增主機面板上可保留 `.glass`，若在內容裡就把文件改成 `.bordered`。【現況】【推論】
- 守門測試（`GlassLevelUsageTests`）需要允許「底部動作列」這個新位置；具體寫法未查，交給實作票。【推論】

### 6.3 若使用者仍要內容區全面採方案 2

- DESIGN.md 要把「內容層不用玻璃」改成「內容層的按鈕例外，用 `.glass`／`.glassProminent`」，並註明這是**刻意偏離** HIG〈Materials〉與 WWDC26 Group Lab 的建議，理由寫進 ADR。【推論】
- 需處理的代價：玻璃後面沒有捲動內容時視覺上近似灰色膠囊（W-6）；半高 sheet 內會形成 glass on glass（W-2）；同畫面多顆小工具玻璃鈕違反「sparingly」（G-1、A-3）；iOS 27 使用者把滑桿調到 fully tinted 或開「減少透明度」時的外觀要另外驗證（W-7）。【推論】

---

## 7. 未查得

- Apple 自家 app（App Store「取得」、Music 頁內、Fitness、Wallet、設定、健康）頁內按鈕是玻璃還是 filled／bordered：沒有找到 Apple 官方文件、session 或 newsroom 的說明。
- Landmarks 精選圖上「Learn More」按鈕的實際樣式：文件把樣式省略成 `//...`，未下載範例原始碼確認。
- WWDC25 219「View Bag」示範按鈕是在內容層還是浮動層：逐字稿看不出，需要看影片畫面。
- HIG 沒有專門談「空狀態」（`ContentUnavailableView`）動作鈕的樣式；本文把空狀態歸為內容層是依 251 的分層定義推論。
- iOS 27 是否改變 `.glass`／`.glassProminent` 在 List 裡的實際繪製（例如自動降級成 bordered）：文件沒寫，需要實機確認。
