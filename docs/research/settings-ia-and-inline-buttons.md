# 「主機」tab 改「設定」tab 的資訊架構，與頁內按鈕一致化（截至 2026-12-04）

範圍：主機 tab、帳號與設定 modal 的現況盤點與重整提案；整個 app 頁面內容區（不含 navigation bar／toolbar）按鈕樣式的盤點與規範。互動原型：`docs/research/settings-ia-and-inline-buttons-prototype.html`（可拋棄）。

標記：【文件】repo 內文件（DESIGN.md、GLOSSARY.md、CHANGELOG.md、ADR、既有研究）；【原始碼】`src/` 的程式碼；【HIG】Apple HIG 一手原文（2026-12-04 從 developer.apple.com 的 JSON 資料端點取得）；【現況】由原始碼推得的目前行為；【推論】本文的判斷；【未查得】沒找到依據。

---

## 結論

1. **混亂的根源是「同一類東西分在兩個入口，且兩邊的導覽規則不同」**。主機相關在主機 tab（第一層頁面、最深 2 階、用展開列補深度）；帳號與 App 設定在頭像開的滿版 modal（一頁長清單、子頁可到第 3 階）。主機同步是會員層級的開關卻放在每台主機的頁面，通知也拆成「每台主機的通知」與「帳號的通知裝置」兩處。【原始碼】【推論】
2. **主機 tab 沒有主機清單**。切換主機只能用頂列電腦圖示的選單（`HostsTab.swift:7`、`:51-63`），一次只看得到一台的狀態，而且在主機 tab 換主機會改到全 app 的「選取中主機」（GLOSSARY:34），連帶影響檔案 tab 與新增聊天。【原始碼】【文件】
3. **「最多 2 階」是靠展開列（DisclosureGroup）硬撐出來的**：`HostPageKind.depth`（`HostHomeLayout.swift:10-20`）把新頁面一律卡在第 2 階，於是「進階」裡塞了圖示、Codex 啟動器與 You Should Know 還原三種不相干的東西（`HostHomeSections.swift:273-287`）。HIG〈Disclosure controls〉說展開列用來「hide details until they’re relevant」，不是用來代替層級。【原始碼】【HIG】
4. **推薦 IA 方案 A「iOS 設定式」**：底部 tab「主機」改名「設定」，根頁上方是帳號卡，接著是「主機」區（每台主機一列，列上看得到狀態，最後一列「新增主機」），再來是一般設定的分類列。主機詳細頁改成短的分類頁，各主題各自推入子頁（通知、Agent、主機服務、連線設定、外觀、進階），不設層數上限，但每一層的進出、列樣式、儲存與錯誤呈現都套同一組規則。理由：與 iOS「設定」App（帳號在最上面、接著分組）的心智模型一致；最常用的主機只要一下就到；每頁變短。方案 B 多一層才到主機，方案 C 只加主機清單、改動最小但沒解決長頁問題。【推論】
5. **多層導覽一致性規則 10 條**（第 5 節）：一律 push＋系統返回、tab bar 全程保留、六種列型、設定值即時生效、只有要跟主機驗證的表單用右上 ✓、錯誤一律放在該頁第一區、需要登入時在同一個堆疊推入帳號頁而不開 modal、破壞性動作在最後一區。【推論】
6. **頁內按鈕目前至少有 6 種主要按鈕的寫法**（形狀 capsule／圓角矩形、大小 `.large`／預設、高度 36／44／不設、滿寬／不滿寬混用），次要按鈕有 `.bordered`、`.bordered`＋`.tint(.secondary)`、`.glass`、純文字四種；拷貝鈕有 `.bordered .small` 與 `.borderless`＋`.listAction()` 兩種；`DataUsageView.swift:199` 的「Reset Statistics」少了 `.destructiveListAction()`。盤點見第 6 節。【原始碼】
7. **推薦按鈕規範方案 1「系統填色分層」**：主要＝`filledProminent` capsule、`.large`、獨立頁面滿寬（一頁最多一顆）；次要＝`.bordered` capsule、灰底主要文字色、跟主要同尺寸；第三＝無框文字；破壞性在清單裡是紅字列、在獨立畫面是灰底紅字；列內動作是 `.listAction()`；小工具鈕是 `.bordered .small`。玻璃樣式只留給浮動面板（DESIGN.md 已規定玻璃不用在內容層）。對照 HIG〈Buttons〉「use style — not size」「Keep the number of prominent buttons to one or two per view」。【HIG】【推論】
8. **會推翻的既有決定**：#503（設定併進帳號 sheet、不再有設定 tab）、#623（帳號與設定是滿版 modal）、#742（主機首頁最深 2 階、攤平首頁）、GLOSSARY「主機首頁」「設定」的_避免_條目、選取中主機的切換規則。**ADR 沒有直接衝突**，但 ADR-0023 的「用量頁」位置要從「帳號與設定」改寫成「設定」。詳見第 8 節。【文件】

---

## 1. 依據

### 1.1 HIG 原文（一手）

| 代號 | 頁面 | 原文 |
|---|---|---|
| ST-1 | [Settings](https://developer.apple.com/design/human-interface-guidelines/settings) | “Minimize the number of settings you offer. Although people appreciate having control over an app or game, too many settings can make the experience feel less approachable, while also making it hard to find a particular setting.” |
| ST-2 | 同上 › General settings | “Put general, infrequently changed settings in your custom settings area. People must suspend what they’re doing to open an app’s or game’s settings area … both apps and games might offer options related to people’s accounts.” |
| ST-3 | 同上 › Task-specific options | “When possible, prefer letting people modify task-specific options without going to your settings area … make these options available in the screens they affect” |
| ST-4 | 同上 › Best practices | “Make settings available in ways people expect.” |
| ST-5 | 同上 › Platform considerations | “No additional considerations for iOS, iPadOS, tvOS, or visionOS.”（HIG 沒有規定 iOS app 內設定要放 tab 還是 modal） |
| TAB-1 | [Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars) | “Make sure the tab bar is visible when people navigate to different sections of your app. If you hide the tab bar, people can forget which area of the app they’re in. The exception is when a modal view covers the tab bar” |
| TAB-2 | 同上 | “Use a tab bar to support navigation, not to provide actions.” |
| TAB-3 | 同上 | “Don’t disable or hide tab bar buttons, even when their content is unavailable … If a section is empty, explain why its content is unavailable.” |
| TAB-4 | 同上 | “If your app’s hierarchy is deep, you might want to use a sidebar to support secondary navigation within a tab.” |
| LT-1 | [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables) | “many apps use lists to express an overall information hierarchy and help people navigate it. For example, iOS Settings uses a hierarchy of lists to help people choose options” |
| LT-2 | 同上 | “If you need to let people drill into a list or table row’s subviews, use a disclosure indicator accessory control.” |
| LT-3 | 同上 | “In general, a table that helps people navigate through a hierarchy persistently highlights the selected row … a table that lists options often highlights a row only briefly before adding an image — such as a checkmark” |
| DC-1 | [Disclosure controls](https://developer.apple.com/design/human-interface-guidelines/disclosure-controls) | “Use a disclosure control to hide details until they’re relevant. Place controls that people are most likely to use at the top of the disclosure hierarchy … with more advanced functionality hidden by default.” |
| BT-1 | [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons) | “In general, use a button that has a prominent visual style for the most likely action in a view … Keep the number of prominent buttons to one or two per view.” |
| BT-2 | 同上 | “Use style — not size — to visually distinguish the preferred choice among multiple options … placing two buttons of different sizes near each other can make the interface look confusing and inconsistent.” |
| BT-3 | 同上 › Role | “a primary button uses an app’s accent color, whereas a destructive button uses the system red color.”；“Don’t assign the primary role to a button that performs a destructive action, even if that action is the most likely choice.” |
| BT-4 | 同上 | “a button needs a hit region of at least 44x44 pt”；“Always include a press state for a custom button.” |
| BT-5 | 同上 › iOS, iPadOS | “Configure a button to display an activity indicator when you need to provide feedback about an action that doesn’t instantly complete.” |

- HIG〈Navigation and search〉、〈Settings〉的 HTML 頁面用 JS 呈現，WebFetch 讀不到內文；改由 `developer.apple.com/tutorials/data/design/human-interface-guidelines/<page>.json` 取得原文。【文件】
- **iOS「設定」App 的多層慣例**：根頁最上面是 Apple 帳號卡、接著分組；每一列是圖示＋名稱＋右側值＋`>`；子頁標題等於點進來那一列的名稱；返回鈕寫上一頁標題；值類的設定即時生效、沒有「儲存」。HIG 只用一句話把 Settings 當作「用列表階層導覽」的例子（LT-1），**沒有一手文件逐項描述 Settings App 的版面規則**。以上慣例是【推論】（依 iOS 實際行為），不是 HIG 原文。【未查得】
- HIG 沒有規定階層深度上限（Tab bars、Lists and tables、Settings 都沒有數字）。【未查得】

### 1.2 repo 內既有決定

- 底部 4 個 tab：聊天、檔案、主機、流量；設定在帳號與設定 sheet（DESIGN.md:144，#503）。【文件】
- tab bar 規則：只有對話與 Pane 終端機／登入 Shell 隱藏（DESIGN.md:150）。【文件】
- 帳號與設定是 modal：iPhone 用 `fullScreenCover`，iPad 用 page sheet（DESIGN.md:152，#623）。【文件】
- 主機首頁：一頁長 List，「最深 2 階」，低頻的用頁內展開（DESIGN.md:175，GLOSSARY:183-185，#742；CHANGELOG.md:18「最多進到第二層」）。【文件】
- 設定頁內容：外觀、用量顯示、鍵盤與觸覺、送出可撤回、App 鎖、支援、關於（DESIGN.md:164；GLOSSARY:353-354 寫「_避免_：設定 tab、設定頁」）。【文件】
- 主色 light `#0B7A5C`／dark `#3CCF9E`，填色上的字淺色白、深色黑；破壞性文字用 `destructiveText`（light `#D70015`／dark `#FF8A82`）（ADR-0011；`AccessibleColors.swift:75-80`）。【文件】【原始碼】
- 清單動作列用 `.listAction()`（主要標籤色），破壞性用 `.destructiveListAction()`（`ListActionStyle.swift:32-44`，#638、#639）；`ListActionColorUsageTests` 守門。【原始碼】
- 既有研究：`hig-audit.md` §0 的 Buttons 引文（BT-1～BT-6）、`ipad-account-button-placement.md`（帳號鈕位置）、`tabbar-hide-on-push.md`（tab bar 隱藏由堆疊根的路徑決定）、`prototype-review-flows.md`（4 個 tab 的分類）。本文沿用，不重做。【文件】

---

## 2. 現況資訊架構

```
底部 tab bar（iPhone，DESIGN.md:144）
├─ 聊天 ─ 頂列［電腦圖示｜＋］＋頭像
├─ 檔案 ─ 頂列［電腦圖示｜上傳］＋頭像
├─ 主機（HostsTab.swift）─ 頂列［電腦圖示＝主機選單（含「新增主機…」）｜＋新增主機］＋頭像
│   └─ 第 1 階：主機首頁（HostOverviewView.swift，一頁長 List，選取中主機那一台）
│       ├─ 連線狀態（狀態列＋動作鈕：再試一次／輸入配對碼／檢查主機／更新 herdr）
│       ├─ 用量（用量圓環卡，就地開關）
│       ├─ 主機通知（開關、▸通知種類〔展開〕、傳送測試通知；沒登入：「登入」→ 開帳號 modal）
│       ├─ Agent（各 Agent 開關）
│       ├─ 工具：登入 Shell ›（第 2 階，隱藏 tab bar）、分享… ›（第 2 階）
│       ├─ 主機服務：版本、自動更新、怎麼更新 ›（第 2 階）、▸已配對裝置〔展開〕
│       ├─ 主機：名稱〔就地編輯，return／離開欄位時存〕、連線設定 ›（第 2 階，右上 ✓ 儲存）、
│       │        使用主機的顏色、▸進階〔展開：圖示、Codex 啟動器、還原筆記〕
│       ├─ 主機同步（會員功能；沒 Plus：Purrdr Plus ›）
│       └─ 移除主機（紅字，確認）
│   ＋ 新增主機引導 ›（第 2 階，每步再 push，HostListFlow.swift:6-22）
├─ 流量 ─ 頂列［電腦圖示］＋頭像；主機明細 ›
└─（頭像，四個 tab 都有）→ 帳號與設定（滿版 modal，左上 X）
    ├─ 沒登入：選擇頁（登入 ›、加入會員 ›）＋〔全部設定區段〕（AccountEntryViews.swift:149）
    │   ├─ 登入頁 → 帳號頁
    │   └─ 加入 1/3 → 2/3 → 3/3 → 完成
    ├─ 後台連不上：ContentUnavailableView＋〔全部設定區段〕（MemberView.swift:114-124）
    └─ 已登入（MemberView.swift:332-430，一頁約 14 區）
        ├─ 頭像與名稱、訂閱提示
        ├─ Purrdr Plus 卡 → Purrdr Plus 頁 ›（第 2 階）→ 通知裝置 ›（第 3 階）
        ├─ 通知裝置 ›
        ├─〔設定區段〕Demo 模式、外觀、用量顯示、鍵盤與觸覺、送出可撤回、App 鎖、支援、診斷記錄、關於
        ├─ 登入方式 ›、已登入裝置 ›
        └─ 登出、刪除會員 →（有訂閱時）訂閱說明頁 ›
```

---

## 3. 問題清單

| # | 嚴重度 | 問題 | 位置 | 依據 |
|---|---|---|---|---|
| P1 | 高 | **沒有主機清單**。多台主機只能用頂列選單一台一台切，看不到全部主機的狀態；要移除或檢查某台得先把它切成選取中主機。原始碼明說「多台主機的管理入口，不另做清單頁」。 | `HostsTab.swift:7`、`:51-63`；`HostPickerViews.swift:5-32` | LT-1、ST-4【推論】 |
| P2 | 高 | **在主機 tab 看別台主機會改到全 app 的選取中主機**（檔案 tab、新增聊天跟著變）。看設定不應該有副作用。 | GLOSSARY:32-34 | 【推論】 |
| P3 | 高 | **帳號與 App 設定擠在同一頁長清單**（已登入約 14 區）；設定區段的位置隨登入狀態移動：沒登入在選擇頁下方、連不上在錯誤卡下方、已登入夾在通知裝置與登入方式之間。 | `MemberView.swift:332-430`、`:114-124`；`AccountEntryViews.swift:149`；`SettingsView.swift:36-149` | ST-1、ST-4【推論】 |
| P4 | 高 | **App 設定的入口是頭像**。頭像一般代表帳號；沒登入、不打算加入會員的人不容易想到外觀、App 鎖在頭像後面。 | DESIGN.md:144、:164 | ST-4【推論】 |
| P5 | 中 | **會員層級的主機同步放在每台主機的頁面**，每台主機都出現同一個開關；Purrdr Plus 頁又寫「到主機分頁開啟」。 | `HostHomeSections.swift:339-375`；DESIGN.md:169 | ST-2【推論】 |
| P6 | 中 | **通知拆兩處**：每台主機的通知在主機首頁，通知裝置在帳號頁；兩處互相引用（「Devices that get notifications are managed in your account」）。 | `HostHomeSections.swift:157`；`MemberView.swift:369-382` | 【推論】 |
| P7 | 中 | **2 階上限靠展開列補**：「進階」混了圖示、Codex 啟動器、還原筆記三種無關內容；通知種類、已配對裝置也是展開列。頁面因此很長。 | `HostHomeLayout.swift:10-20`；`HostHomeSections.swift:155-161`、`:273-287`；`HostOverviewView.swift:200-215` | DC-1 |
| P8 | 中 | **層數規則只在主機 tab 有**：帳號 modal 裡 Purrdr Plus → 通知裝置已是第 3 階；主機同步列又從主機首頁推入 Purrdr Plus 頁（第 2 階）。同一頁在不同入口的深度不同。 | DESIGN.md:169；`HostHomeSections.swift:357-362` | 【推論】 |
| P9 | 中 | **編輯與儲存方式有四種**：主機名稱就地編輯、return 或離開欄位才存；連線設定是右上 ✓ 儲存＋放棄確認；開關與勾選即時生效；通知裝置改名是 alert 裡的欄位＋「儲存」。 | `HostHomeSections.swift:249-262`；`HostEditorView.swift:107-123`；`PushDevicesSection.swift:107` | 【推論】 |
| P10 | 中 | **錯誤與狀態呈現位置不一**：主機首頁的錯誤在最底一區（`ErrorLabel`）；帳號頁連不上在中間的卡片裡附「Try Again」列；帳號整頁連不上用 `ContentUnavailableView`；主機服務讀不到是區內「Try Again」列。 | `HostOverviewView.swift:42-48`；`MemberView.swift:344-356`、`:114-122`；`HostServiceSection.swift:35-36` | 【推論】 |
| P11 | 中 | **需要登入時跨 modal**：主機首頁的「登入」開帳號滿版 modal，登入後要關 modal 回到主機頁。 | `HostHomeSections.swift:11-21`；DESIGN.md:175 末句 | 【推論】 |
| P12 | 低 | **文件／註解跟不上**：`HostAgentSettingsModel.swift:5` 還寫「Agent 子頁」；`MemberView.swift:6`、`:13` 還寫步驟卡與「通知」區塊；`SettingsView.swift:22` 寫「主機頁」；`PlanUsageModel.swift:222`、`:238`、`UsageSectionModel.swift:8` 寫「設定 tab」；DESIGN.md:173 說新增主機引導的拷貝鈕是 `.glass`，程式是 `.bordered`（`AddHostGuideView.swift:824`、`:839`）。 | 同左 | 【原始碼】 |

---

## 4. 新的資訊架構提案

共同前提（三案都適用）【推論】：

- 底部 tab 變成 **聊天、檔案、流量、設定**（設定放最後，iOS 慣例；數量仍是 4，不違反 TAB-2／Tab bars「fewer tabs」）。
- 設定 tab 是一般的 tab 頁面，不是 modal；頂列只有大標題「設定」與右上「＋」（新增主機），**不再有電腦圖示主機選單**——主機清單取代它。
- 在設定裡看某台主機**不改選取中主機**（檔案 tab、新增聊天仍用自己的電腦圖示選單）。
- 頭像鈕：其他 tab 的頭像改成「切到設定 tab、捲到帳號卡」的捷徑，或直接拿掉（待使用者決定，見第 9 節）。
- 深層連結 `purrdr://settings` 改成切到設定 tab；可擴充 `purrdr://settings/host/<id>`。

### 方案 A：iOS 設定式（推薦）

```
設定（第 1 層，大標題）
├─ 帳號卡（頭像、名稱、「Purrdr Plus・已開通」／「登入或加入會員」）› 帳號
│   └─ 帳號：Purrdr Plus ›、通知裝置 ›、主機同步（開關）、登入方式 ›、已登入裝置 ›、登出、刪除會員
├─ 主機（每台一列：圖示、名稱、狀態圓點＋一行副標）
│   ├─ Studio Mac ›（第 2 層）
│   │   ├─ 狀態卡（連線狀態＋唯一動作鈕）
│   │   ├─ 用量（圓環卡）
│   │   ├─ 通知 ›（開關、通知種類〔勾選列〕、傳送測試通知）
│   │   ├─ Agent ›（各 Agent 一列）→ Claude Code ›（第 4 層：啟用、偵測結果、Hook 與手機核准〔ADR-0020〕）
│   │   ├─ 主機服務 ›（版本、自動更新、怎麼更新 ›、已配對裝置 ›）
│   │   ├─ 登入 Shell ›、分享… ›
│   │   ├─ 名稱 ›（文字欄位頁，返回即存）、連線設定 ›（✓ 儲存）、外觀 ›、進階 ›
│   │   └─ 移除主機
│   └─ 新增主機（列）→ 新增主機引導
├─ 一般：通知 ›（所有主機的通知總覽＋通知裝置捷徑）、外觀 ›、聊天與輸入 ›（Return 送出、觸覺、送出可撤回、用量顯示）、App 鎖 ›、Demo 模式
└─ 支援 ›、關於 ›
```

- 優點：與 iOS 設定 App 同構；主機一下就到、狀態一眼看全；每頁短；主機同步回到帳號層級（P5）；登入在同一個堆疊（P11）。【推論】
- 缺點：最常用的主機首頁從第 1 層變第 2 層（多一下）；用量圓環卡從 tab 根頁退到第 2 層；改動面最大（主機首頁拆子頁）。【推論】

### 方案 B：根頁只放分類

```
設定
├─ 帳號卡 ›
├─ 主機 ›（值「3 台」）→ 主機清單（第 2 層）→ Studio Mac（第 3 層）→ Agent（第 4 層）→ Claude Code（第 5 層）
├─ 通知 ›、外觀 ›、聊天與輸入 ›、App 鎖 ›、Demo 模式
└─ 支援與關於 ›
```

- 優點：根頁最短、最穩定（不隨主機數變長）；每一層都只有一種東西。【推論】
- 缺點：最常用的主機多一層；主機狀態要點進去才看得到；最深到第 5 層。【推論】

### 方案 C：只補主機清單（改動最小）

```
設定
├─ 帳號卡 ›（現有帳號頁，改成 push）
├─ 主機（每台一列）→ 主機首頁（沿用 #742 攤平長頁與展開列）
└─ App 設定 ›（現有 SettingsSections 整段搬進一頁）
```

- 優點：大部分畫面直接沿用；只改 tab 與加清單頁。【推論】
- 缺點：主機首頁仍是長頁＋展開列（P7 不變）；App 設定被藏到一列裡；「主機首頁」與「App 設定」兩種頁的版面規則仍不同。【推論】

---

## 5. 多層導覽一致性規則（解除 2 階上限後）

1. **往下一層一律 push**：列尾 `>` 由系統 `NavigationLink` 給（延用 DESIGN.md「列尾 `>` 一律 push」）；子頁標題＝點進來那一列的文字；左上系統返回（寫上一頁標題）、左緣滑回。不用 sheet、不就地換內容。（LT-2）
2. **tab bar 在設定 tab 的每一層都保留**，例外只有登入 Shell（底部被按鍵列佔用，沿用 DESIGN.md:150）。（TAB-1）
3. **不設層數上限，但有兩條約束**：每頁最多約 5 區；同一頁要到第 4 層以上時，第 2 層必須是「主題分類頁」（例：主機詳細頁），不能把不相干的設定塞進同一個展開列。展開列只用在「同一主題的進階細節」（DC-1）。【推論】
4. **六種列型，全 app 同樣長相**：
   - 導覽列：圖示（選用）＋名稱＋右側目前值（次要色）＋`>`。
   - 開關列：`Toggle`，即時生效。
   - 勾選列：inline `Picker`，選中打勾（沿用 #313）。
   - 動作列：`.listAction()`，主要標籤色文字＋次要色圖示，無 `>`。
   - 破壞性列：`.destructiveListAction()`，自成最後一區，**一律置左**（目前「移除主機」置中、「刪除會員」置左，不一致）。
   - 資訊列：`LabeledContent`，不可點。
5. **儲存方式只有兩種**：
   - 設定值（開關、勾選、步進、文字欄位頁）**即時生效**，沒有儲存鈕；名稱這類文字欄位改成推入一頁單欄位編輯、返回或按 return 時存（iOS 設定〈一般 › 關於本機 › 名稱〉的做法【推論】）。
   - 要跟主機驗證才算數的表單（連線設定、新增主機、配對）用右上 ✓（`ModalConfirmToolbar`）＋放棄確認，主要按鈕「測試連線」在表單內。
6. **空狀態**：清單空了在原位顯示 `ContentUnavailableView`（說明＋一顆主要按鈕），不隱藏區段、不停用 tab（TAB-3）。設定根頁沒有主機時，主機區換成空狀態卡＋「新增主機」。
7. **錯誤與狀態一律在該頁第一區**：一行 `ErrorLabel`＋一顆動作（再試一次）；整頁都拿不到資料時才用 `ContentUnavailableView`。不放在頁底。
8. **需要登入或 Plus 時不跨 modal**：列右側寫「需要登入」，點了在同一個堆疊推入帳號頁；登入完返回原頁。付費牆維持 sheet（App Store 購買流程）。
9. **路徑模型一個**：設定 tab 用一個 `SettingsRoute`（取代 `HostRoute`＋`HostPageKind.depth`）；守門測試從「每頁 depth ≤ 2」改成「每個路由都有標題與父路由、標題等於父頁那一列的文字」。【推論】
10. **同一頁只從一個父頁進入**：Purrdr Plus 頁、通知裝置頁只在帳號底下；其他地方要連過去就用深層連結切到那條路徑，不在別的堆疊再推一份（解 P8）。【推論】

---

## 6. 頁內按鈕盤點

範圍：`src/` 全部 `.swift`，不含 toolbar 項目（頂列 ✓、X、＋、電腦圖示）與選單／alert／confirmationDialog 內的按鈕。計數（`grep`）：`filledProminentButtonStyle()` 23 處（含定義）、`.buttonStyle(.bordered)` 12、`.borderless` 13、`.plain` 23、`.glass` 6、`.listAction()` 41、`.destructiveListAction()` 7、`role: .destructive` 36。【原始碼】

### 6.1 主要（填色）

| 位置 | 畫面／按鈕 | 樣式 | 形狀 | 大小 | 寬度 |
|---|---|---|---|---|---|
| `AgentListView.swift:212-215` | 聊天空狀態「Add Host」 | filled | capsule | `.large` | 內容寬 |
| `WelcomeView.swift:48-51` | 歡迎頁「Add Host」 | filled | 預設 | 預設 | 內容寬（`frame` 套在按鈕外，填色不滿寬） |
| `AccountEntryViews.swift:428-436` | 登入／加入步驟底部 | filled | capsule | 預設＋`minHeight 44` | 滿寬 |
| `AddHostGuideView.swift:745-756` | 新增主機引導每步 | filled | capsule | `.large`＋`minHeight 36` | 滿寬 |
| `PlusCardView.swift:46-54` | 帳號頁 Plus 卡 | filled | capsule | `.large` | 滿寬 |
| `PlusView.swift:251-257` | 付費牆「訂閱」 | filled | 預設（圓角矩形） | `minHeight 44` | 滿寬 |
| `NewChatView.swift:166-171` | 「Start New Chat」 | filled | 預設 | `minHeight 44` | 滿寬 |
| `HostEditorView.swift:484-495` | 連線設定「Test Connection」 | filled | capsule | `minHeight 36` | 滿寬 |
| `HostOverviewView.swift:352-367` | 狀態列「Enter Pairing Code」「Check Host」「Update herdr」 | filled | 預設 | 預設 | 內容寬 |
| `AppLockViews.swift:63-69` | 鎖定畫面「Unlock」 | filled | 預設 | `.large` | 內容寬 |
| `SecretCheckViews.swift:70-77` | 機密偵測「Back to Editing」 | filled | 預設 | `.large` | 滿寬 |
| `ChangesView.swift:454-461` | Git 評論「Send Comments」 | filled | 預設 | `minHeight 44` | 內容寬 |
| `PaneTerminalView.swift:227-235` | 終端機「Take Over」「Reconnect」 | filled | 預設 | `frame(minHeight:44)` 套在外面 | 內容寬 |
| `TailscaleCheckView.swift:68-73` | Tailscale 檢查「Open Sign-In Page」 | filled（`Link`） | 預設 | `minHeight 44` | 內容寬 |

→ 同樣是「這一頁的主要動作」，形狀兩種、高度四種（預設／36／44／`.large`）、寬度兩種。【原始碼】BT-2 說用樣式而不是尺寸區分，尺寸不一致本身就是 HIG 指的「confusing and inconsistent」。【HIG】【推論】

### 6.2 次要與第三

| 位置 | 按鈕 | 樣式 |
|---|---|---|
| `PlusCardView.swift:56-63` | 「Manage Subscription」 | `.bordered` capsule `.large` 滿寬 |
| `SecretCheckViews.swift:78-87` | 「Send Anyway」 | `.bordered`＋`.tint(.secondary)`＋`.foregroundStyle(.primary)` `.large` |
| `TailscaleCheckView.swift:74-77` | 「Cancel」 | `.bordered`、`role: .cancel` |
| `AddHostGuideView.swift:636-645` | 「Use What I Typed」 | `.glass` `.large` |
| `AddHostGuideView.swift:686-690`、`:725-727`、`:738-740` | 「Import a Key…」「Cancel」 | `.glass` 預設 |
| `PairingCodeScanner.swift:87`、`:91` | 手電筒、「Enter Manually」 | `.bordered` |
| `CrashNoticeBanner.swift:31`、`:34` | 分享、「Dismiss」 | `.bordered` |
| `HostOverviewView.swift:348-350` | 離線「Try Again」 | `.bordered`（同一列的其他狀態都是 filled） |
| `AccountEntryViews.swift:308-310` | 「Not Now」 | 沒指定（系統預設文字鈕） |
| `AccountEntryViews.swift:311-319` | 恢復購買、條款、隱私 | `.borderless` footnote |
| `WelcomeView.swift:52-55` | 「Start Demo Mode」 | `.borderless` |
| `HostPushSection.swift:22-23` | 「Pair This Host First」 | `.borderless` subheadline（主機首頁同一個動作是 `.listAction()` 列，`HostHomeSections.swift:91-98`） |

### 6.3 小工具鈕（拷貝、分享）

| 位置 | 樣式 |
|---|---|
| `AddHostGuideView.swift:816-826`、`:828-841` | `.bordered` `.small` `.tint(.primary)`（DESIGN.md:173 寫 `.glass`，文件與程式不一致） |
| `ConversationView.swift:411-414` | `.bordered` `.small` `.tint(.primary)` |
| `HostPushSection.swift:286-288`、`HostServiceUpdateView.swift:84-87` | `.borderless`＋`.listAction()` |
| `DataUsageView.swift:297-299` | 篩選膠囊 `.bordered` capsule |

### 6.4 清單動作列、空狀態、破壞性

- 清單動作列：`SettingsView.swift:106-120`、`:137`，`MemberView.swift:408-410` 等一律 `.listAction()`，符合 #638。帳號頁「連不上」卡片裡的「Try Again」（`MemberView.swift:348-349`）是 VStack 內的 `.listAction()`，不是獨立列。【原始碼】
- 空狀態（`ContentUnavailableView` 的 actions）：多數「Try Again」不指定樣式（`AgentListView.swift:228`、`:239`，`ChangesView.swift:182`，`FolderBrowserView.swift:160`，`MemberView.swift:120`，`NewChatView.swift:503`，`PairingCodeScanner.swift:111`），只有聊天空狀態的「Add Host」是 filled capsule large（`AgentListView.swift:212-215`）。【原始碼】
- 破壞性：
  - `HostOverviewView.swift:170-173`「Remove Host」：`.destructiveListAction()`＋`.frame(maxWidth: .infinity)`（置中）。
  - `MemberView.swift:423-424`「Delete Member」：`.destructiveListAction()`（置左）。
  - `SettingsView.swift:170-173`「Clear Records」：有圖示、置左。
  - **`DataUsageView.swift:198-199`「Reset Statistics」：`role: .destructive` 但沒有 `.destructiveListAction()`**，在 List 的 Section 裡（`:67-68`），深色模式吃系統紅，對比不到 4.5:1（DESIGN.md「保留的自訂色」）。`ListActionColorUsageTests` 沒擋到，推測是因為按鈕寫在 `List` 外的計算屬性 `resetButton`，掃描器看不到它在清單內。【原始碼】【推論】

### 6.5 不一致摘要

1. 主要按鈕沒有共用元件，每個畫面自己組形狀、高度與寬度（6.1）。
2. 次要按鈕有 `.bordered`、`.bordered`＋灰 tint、`.glass`、無樣式四種，而且「次要」與「主要」並排時尺寸常不同（`AddHostGuideView.swift:636-645` 的 36pt 玻璃 vs 主要的 36pt filled，`AccountEntryViews.swift:308` 的文字鈕 vs 44pt filled）。
3. 同一個動作在不同畫面長相不同：「Try Again」有 filled（`AddHostGuideView.swift:735`）、bordered（`HostOverviewView.swift:348`）、動作列、系統預設四種；「Pair This Host First」有 borderless 與動作列兩種；「Copy」有 bordered small 與 borderless 列兩種。
4. 破壞性列對齊不一、一處漏套樣式。
5. 玻璃樣式出現在內容層以外的引導面板（合規），但 `.glass` 也被當成一般次要按鈕的選項之一，讓「次要長怎樣」沒有單一答案。

---

## 7. 按鈕規範

### 7.1 三套方案（原型裡並排比較）

| 層級 | 方案 1「系統填色分層」（推薦） | 方案 2「Liquid Glass」 | 方案 3「清單列優先」 |
|---|---|---|---|
| 主要 | `filledProminent`、capsule、`.large`；獨立頁與底部列滿寬，清單內狀態卡內容寬；一頁最多一顆 | `.glassProminent` capsule `.large` | 只在底部 `safeAreaBar` 或右上 ✓；清單內沒有填色鈕 |
| 次要 | `.bordered` capsule、灰底（`.tint(.secondary)`）＋主要標籤色字，**與主要同尺寸** | `.glass` capsule 同尺寸 | 動作列（`.listAction()`） |
| 第三 | 無框文字（`.borderless`），主色 | 無框文字 | 無框文字 |
| 破壞性（清單內） | 最後一區的紅字列（`.destructiveListAction()`），置左 | 同左 | 同左 |
| 破壞性（獨立畫面） | `.bordered` 灰底紅字；確認一律 confirmationDialog | `.glass` 紅字 | 紅字列 |
| 列內動作 | `.listAction()` | `.listAction()` | `.listAction()` |
| 小工具鈕 | `.bordered` `.small` capsule `.tint(.primary)` | `.glass` `.small` | 動作列（拷貝指令） |
| 空狀態 | 建立類：主要（filled capsule large）；重試類：次要（bordered） | glassProminent／glass | 主要（唯一例外的填色鈕） |
| 進行中 | 按鈕內 `ProgressView`＋改字（「測試中…」），不另放停用鈕 | 同左 | 同左 |

### 7.2 推薦方案 1 的理由

- 直接對應 HIG〈Buttons〉的層級：主要用 prominent（BT-1）、其餘用較不突出的樣式且同尺寸（BT-2）、主要用主色、破壞性用紅（BT-3）。【HIG】
- 符合 ADR-0011「主色節制」與 #638：次要按鈕不填主色，畫面上只有一塊主色。【文件】
- 方案 2 的玻璃放在內容層違反 DESIGN.md「Liquid Glass」節（玻璃只給浮動控制，內容層用 `.background.secondary`）；只適合新增主機引導的浮動面板（那裡已經是玻璃，可保留為例外）。【文件】
- 方案 3 最像 iOS 設定，但空狀態、狀態卡（例如「輸入配對碼」）的關鍵動作會變成一般列，辨識度下降——`HostEditorView.swift:484` 的註解記錄過「一般文字看不出是按鈕」的實機回報。【原始碼】

### 7.3 落地方式（方案 1）

- 新增一組共用修飾：`primaryAction(fullWidth:)`、`secondaryAction(fullWidth:)`、`utilityAction()`（內部是既有的 `filledProminentButtonStyle()` 與 `.bordered`），畫面不再自己寫 `buttonBorderShape`／`controlSize`／`minHeight`。【推論】
- 守門測試（比照 `ListActionColorUsageTests`）：畫面檔不得直接寫 `.buttonStyle(.bordered)`、`.borderedProminent`、`filledProminentButtonStyle()`（只能透過共用修飾）；同一個 View 檔最多一個 `primaryAction`；`role: .destructive` 不論寫在 List 內或計算屬性都要 `.destructiveListAction()` 或 `secondaryAction(destructive:)`。【推論】

---

## 8. 與 ADR／DESIGN.md／GLOSSARY 的衝突

| 既有決定 | 位置 | 衝突 | 為何值得重新檢討【推論】 |
|---|---|---|---|
| 設定併進帳號 sheet、不再有設定 tab（#503） | DESIGN.md:144、:164；GLOSSARY:353-354；CHANGELOG.md:130 | 恢復「設定」tab | #503 是為了把 tab 收到 4 個；本案用設定 tab 取代主機 tab，數量仍是 4；入口從頭像改成 tab，符合 ST-4「people expect」 |
| 帳號與設定是滿版 modal（#623） | DESIGN.md:152、:154 | 帳號與設定改成 tab 內的 push 頁 | modal 讓「登入」要跨堆疊（P11）；HIG 只說 modal 是「temporary and self-contained」（TAB-1），帳號與設定不是暫時性任務 |
| 主機首頁最深 2 階、攤平首頁（#742） | DESIGN.md:175；GLOSSARY:183-185；CHANGELOG.md:18；`HostHomeLayout.swift:10-20` | 解除層數上限，主機詳細頁拆子頁 | 使用者明確要求解除；上限造成「進階」混雜（P7） |
| 主機 tab 的清單只改選取中主機 | GLOSSARY:34 | 設定裡看主機不改選取中主機 | 看設定不應有副作用（P2） |
| tab bar 規則只列到第二層 | DESIGN.md:150 | 改成「設定 tab 每一層都保留」 | 原規則在多層下沒定義 |
| 「主機通知只在主機首頁」「主機同步只在主機首頁」 | GLOSSARY:188；DESIGN.md:169 | 主機同步移到帳號頁；Plus 頁說明改寫 | 主機同步是會員層級（P5） |
| ADR-0023 用量頁在「帳號與設定」 | GLOSSARY:223 | 位置改成「設定 › 用量」 | 只是位置名稱，ADR 內容（依 Agent 分段、不加總）不變 |
| ADR-0007、0011、0013、0015、0018 | docs/adr | **沒有衝突**。0007（只有訂閱功能需要登入）在新 IA 仍成立；0011 的主色規則是按鈕方案 1 的依據；0013 的「每種 Agent 一份設定檔」正好支撐「Agent › Claude Code」第 4 層；0018（所有主機都要主機服務）讓「主機服務 ›」變成每台主機都有的子頁，更適合獨立成頁 | — |
| DESIGN.md:173 引導拷貝鈕是 `.glass` | DESIGN.md:173 | 與程式不符（`.bordered`） | 規範定案時一起修正文件 |

依 ADR 慣例，採用後應新增一份 ADR（例如「設定 tab 與多層導覽」）記錄取代 #503／#623／#742 的部分，並更新 DESIGN.md、GLOSSARY.md。

---

## 9. 建議的落地順序

每一步都照 TDD（先寫失敗的測試），可各自合併。【推論】

1. **決策與文件**：使用者在原型選定 IA 與按鈕方案；寫 ADR；改 DESIGN.md（tab、tab bar 規則、設定頁、主機首頁、按鈕節）與 GLOSSARY（設定、主機首頁、選取中主機）。另外請使用者決定頭像鈕的去留。
2. **按鈕規範（與 IA 無關，可先做）**：共用修飾＋守門測試；先修 `DataUsageView.swift:199` 漏套的破壞性樣式；再逐檔遷移第 6 節的盤點。
3. **導覽骨架**：`SettingsRoute` 取代 `HostRoute`／`HostPageKind`；主機 tab 改名設定、移到最後；根頁加主機清單（方案 A 的主機區）；看主機不改選取中主機。
4. **帳號與 App 設定搬進設定 tab**：帳號卡 push 帳號頁；`SettingsSections` 拆成分類子頁；`purrdr://settings` 改切 tab；登入需求改同堆疊推入（P11）。
5. **主機詳細頁拆子頁**：通知、Agent（含每種 Agent 的第 4 層）、主機服務、外觀、進階；拿掉補層數用的展開列；主機同步移到帳號頁。
6. **編輯一致化**：名稱改單欄位頁；錯誤一律移到頁首（P9、P10）。
7. **清理**：第 3 節 P12 的過時註解與文件。

---

## 10. 未查得

- HIG 沒有 app 內設定的階層深度上限，也沒有逐項描述 iOS「設定」App 的版面規則；本文對 Settings App 慣例的描述是【推論】。
- HIG〈Settings〉的 iOS 段落寫「No additional considerations」，沒有說 app 內設定該放 tab 還是 modal。
- `secondaryText` 淺色的實際色碼沒有在文件中找到（DESIGN.md 只說系統 3.4:1 不足而自訂）；原型用近似值 `#6C6C70`。
- `.glass`／`.glassProminent` 在 iOS 27 的實際外觀只能以 CSS 近似；原型的玻璃不是實機樣子。
- 頭像鈕在新 IA 下的去留，沒有一手依據（`ipad-account-button-placement.md` 結論 1 也說 HIG 沒有規定），要由使用者決定。

---

## 使用者決定（2026-12-04）

- **IA 採方案 A**（iOS 設定式：tab 改為聊天／檔案／流量／設定，設定根頁＝帳號卡、主機清單、一般設定、支援與關於）。
- **其他 tab 的頭像鈕拿掉**，帳號只從設定 tab 進入。
- **按鈕規範傾向方案 2（Liquid Glass）**，但待確認是否符合 iOS 26／27 慣例；外部查證見 `docs/research/ios27-inline-button-glass-convention.md`。
- **按鈕定版（2026-12-04）**：不採方案 2。內容區一律方案 1 的實色樣式（底部固定區、浮動區也不用玻璃），按鈕一律置中膠囊，顏色只有主色與紅色（實心＝主要／真的破壞，淡底＝次要／警告）；卡片內工具 34pt；清單列不是按鈕。設計案例見 `inline-button-unified-cases.html`，決策記錄見 ADR-0025。
