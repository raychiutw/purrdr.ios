# 聊天列表改成「所有主機合成一個列表」:t3code 的做法與三個版面方案

研究日期:2026-12-09。唯讀研究,沒有改程式碼、沒有跑 build 或測試。

目的:聊天列表從「主機 · Workspace 分段」改成類似 t3code 的單一列表——主機只是列上的一個欄位,另有主機篩選與排序;每列都看得到**主機、Workspace、Tab 名稱、Agent 名稱**。本文先整理 t3code 一手原始碼與文件、Purrdr 現況與 HIG 規範,最後給三個版面方案供三選一。

| 來源 | 分支 @ commit | 備註 |
| --- | --- | --- |
| t3code | `main` @ `b341950939`(2026-12-04) | 本機 `~/Projects/t3code`,與 `purrdr-vs-paseo-t3code.md` 同一版 |
| purrdr.ios | `chore/sync-host-59562925` @ `eb719cfa` | 目前工作目錄 |
| Apple HIG | 2026-12-09 從 `developer.apple.com/tutorials/data/design/human-interface-guidelines/<頁>.json` 取得 | Search fields、Pull-down buttons、Menus、Lists and tables、Toolbars |

證據格式 `repo/路徑:行號`;`t3/` 是 t3code 根目錄,`ios/` 是 purrdr.ios。

詞彙對照(t3code → Purrdr,只為閱讀方便,不是要改 Purrdr 用詞):Environment(一台跑 T3 server 的機器,`t3/docs/user/remote-access.md:30,41`)≈ **主機**;Project ≈ **Workspace**(粗略對應,t3 的 project 是一個資料夾/repo);Thread ≈ **聊天**(Purrdr 一列是一個 Tab);Provider ≈ **Agent** 種類。

---

## 1. t3code 的 thread 列表怎麼組織

### 1.1 所有 environment 合成一個列表,不分主機

- mobile 首頁是單一 thread 列表,所有 environment 的 thread 混在一起;environment 只是篩選條件。篩選值 `selectedEnvironmentId: EnvironmentId | null`,`null` 是全部(`t3/apps/mobile/src/features/home/home-list-options.ts:12-16,22-31`)。
- 列表依**狀態分段**,不是依主機或專案分段:段落是 Pinned、Active、Working、Snoozed、Settled(`t3/packages/client-runtime/src/state/threadList.ts:132-143`;組成順序 `t3/apps/mobile/src/features/threads/threadListV2.ts:537-637`)。
  - Working 段落:正在跑的 thread 收進 Active 下方的 Working,跑完、失敗或需要輸入時回到 Active 最上面(`t3/docs/user/thread-sidebar.md:41-45`)。
  - 「依專案分組」只是 web/desktop 的 Labs 開關(Boring sidebar),預設關,開了之後 Working 段落與拖曳排序都停用(`t3/docs/user/thread-sidebar.md:47-49`)。mobile 沒有依專案分組的列表。
- **只有連了兩台以上才顯示 environment 名稱**:`Object.keys(props.savedConnectionsById).length > 1` 才把 `environmentLabel` 傳給列,否則是 `null`、整個欄位不畫(`t3/apps/mobile/src/features/home/HomeScreen.tsx:545-549,628-632`)。

### 1.2 篩選:environment 與 project 兩顆單選選單,放在列表最上面

- iOS 上篩選是列表頂端一排可橫捲的**選單膠囊**(`ListFilterMenu`):「All environments」與「All projects」兩顆,各自單選(`state: "on"/"off"`),有篩選時多一顆 `xmark.circle.fill`「Reset thread filters」(`t3/apps/mobile/src/features/home/ThreadListFilters.tsx:28-104`)。放在 list header,不是導覽列(`t3/apps/mobile/src/features/home/HomeScreen.tsx:765-787`)。
- 另一份同樣內容的 app bar 選單,分「Environment」「Project」兩節,第一項是「All environments — Show threads from every environment」(`t3/apps/mobile/src/features/home/home-list-filter-menu.ts:34-89`)。
- 選單裡的 environment 依名稱字母排序、只列啟用的(`home-list-filter-menu.ts:16-27`)。
- **只有篩選範圍會存下來,排序每次開 app 重來**(`home-list-options.ts:53-69` 的註解「Only the scope persists; the sort order is per session」)。選的 environment 已不存在時自動退回全部(`home-list-options.ts:82-90`)。

### 1.3 排序

- 設定值只有兩種:`updated_at`、`created_at`,預設 `updated_at`(`t3/packages/contracts/src/settings.ts:88-90`;project 另多一種 `manual`,`:84-86`)。
- `updated_at` 實際比的是**使用者最後一次自己送出訊息的時間**(Agent 用 user 角色送的不算),沒有就用建立時間(`t3/packages/client-runtime/src/state/threadSort.ts:90-126,128-138`)。同時間以 id 決勝(`:150-163`)。
- 各段落各自排序:Pinned 依手動順序鍵、Active 依「最近回到 Active」或手動順序、Working 依送出時間、Settled 依結束時間(`t3/packages/client-runtime/src/state/threadList.ts:263-271`)。
- 沒有「依名稱」或「依 environment」排序。依主機排在一起只能靠篩選。

### 1.4 一列顯示什麼

列的版面是可自訂的「三行 + 隱藏」模型,欄位清單在 `t3/packages/client-runtime/src/threadRowLayout.ts:7-30`:標題、專案圖示、專案名稱、Environment、分支、終端機、PR、Issue、Provider(Agent)、子 Agent、時間與狀態。

**mobile 預設**(`threadRowLayout.ts:106-113`):

```
top:    [專案圖示] [標題,最多 2 行]            [時間/狀態]
bottom: [Environment 圖示+名稱]  ……  [PR] [Provider 圖示+名稱]
hidden: 專案名稱、分支、終端機、子 Agent、Issue
```

- **專案名稱預設隱藏**,只留專案圖示(favicon)。
- 標題預設 `wrap`(2 行),`truncate` 是 1 行(`thread-list-v2-items.tsx:2083-2092`)。
- Environment 有 `wide`(機器圖示+名稱)與 `compact`(只有圖示)兩種形式(`threadRowLayout.ts:35-45`);名稱一行、可被擠(`shrink`,`thread-list-v2-items.tsx:2120-2137`)。
- Provider 顯示 logo 加名稱,名稱一行、**中間省略**、最大寬 140pt(`thread-list-v2-items.tsx:2237-2266`)。
- 「keep lines」:中、下行沒內容也保留,讓每張卡片等高(`threadRowLayout.ts:59-65,112`)。

### 1.5 狀態指示

- 狀態優先序:approval > input > request(guest)> 連線狀態(connecting/reconnecting/offline)> waiting > preparing > working > idle 算 waiting > failed/limited > ready(`t3/packages/client-runtime/src/state/threadStatus.ts:52-85`)。
- 每種狀態是**文字 + SF Symbol + 顏色**,例如 Approval `exclamationmark.shield`、Input `questionmark.bubble`、Working `circle.dashed`、Done `checkmark.circle`(`thread-list-v2-items.tsx:124-195`)。
- 狀態放在時間的位置:有狀態顯示狀態,沒有才顯示時間(`threadRowLayout.ts:22-28`)。
- 忙碌中(working/waiting/preparing)的列整列變淡(`t3/apps/mobile/src/features/threads/thread-row-emphasis.ts:3-12`;`threadStatus.ts:95-118`)。

### 1.6 VoiceOver

列的朗讀順序是「標題、狀態(沒有就時間)、Provider 名稱、有排隊訊息、正在重新產生標題」(`threadListV2.ts:295-325`)。**environment 與專案名稱不在朗讀句子裡**(找不到它們被念出的程式碼)。

### 1.7 找不到的

- t3code 沒有每台主機的顏色或縮寫標籤(找不到相關欄位)。
- 沒有多選 environment 篩選(兩處都是單選)。
- 沒有針對大字級的版面規則可對照(React Native 的 `numberOfLines` 在任何字級都一樣截斷,找不到 Dynamic Type 專屬處理)。

---

## 2. Purrdr 現況

### 2.1 版面:每個「主機 · Workspace」一段

- 聊天 tab 只有 Spaces 一種呈現:每台主機的每個 Workspace 一段,段落標題是主機圖示加「主機 · workspace」,段內每個 Tab 一列(`ios/DESIGN.md:219-220`;`ios/src/PurrdrFeatures/SpacesListView.swift:27-47,137-160`)。
- 主機順序:**選取中主機在前,其他依主機清單順序**;Workspace 依主機上的順序,Tab 依 Tab 順序(`ios/src/PurrdrAgentFeatures/MergedAgentListModel.swift:99-100`;`SpacesProjection.swift:159-182,197`)。
- 最上面另有「需要你」段落(N 個聊天需要你),那些列**同時留在原段落**,依「變成需要你的時間」新到舊,最新一列標「剛剛」(`SpacesListView.swift:50-60`;`NeedsYouSection.swift:6-31`)。
- 段落標題的長按選單有 Workspace 動作與「在此新增聊天」(#537)(`SpacesListView.swift:40-46`;`WorkspaceActionsViews.swift:148-154`)。**改成單一列表時,這些動作要另找位置**(列的長按選單 `workspaceActionsMenu` 已有 Workspace 動作,`WorkspaceActionsViews.swift:123-129`)。

### 2.2 一列的欄位(郵件式三層)

`ChatRowContent`(`ios/src/PurrdrAgentFeatures/ChatRowContent.swift:4-53`)與 `ChatRowView`(`ios/src/PurrdrFeatures/ChatRowView.swift:5-120`):

| 位置 | 內容 |
| --- | --- |
| 左 | 48pt Agent 種類頭像(字母方塊),右下四色狀態圓點(實心未讀、空心已讀) |
| 第 1 行 | Tab 名稱(`headline`);沒有名稱時用內容標題或「Tab N」 |
| 第 2 行 | 「離開期間」小標籤 + session 標題(與第 1 行相同就省略) |
| 第 3 行 | 預覽(「Waiting for your input」、「You: …」) |
| 右 | 時間(工作中是「Now」),下方用量環 |

- **列上沒有主機名稱、也沒有 Workspace 名稱**——兩者只在段落標題。**也沒有 Agent 名稱文字**,只有頭像字母(C、X…,`ios/src/PurrdrCore/AgentProfile.swift:239-249`);名稱只在 VoiceOver 句子裡。
- 一般字級每行 1 行截斷;AX 字級不限行數、右欄堆到文字下方(`ChatRowContent.swift:79-82`;`ChatRowView.swift:19-37`)。段落標題放大上限 accessibility1(`SpacesListView.swift:149-150`;`DESIGN.md:250`)。
- VoiceOver 句子:Tab 名稱、session 標題、Agent 種類、狀態、離開期間、預覽、時間、用量(`ChatRowView.swift:122-146`)。主機與 Workspace 靠段落標題(有 header 特徵)提供。

### 2.3 主機篩選(目前主機)

- 頂列電腦圖示的選單是系統 `Picker`:「All Hosts」加每台主機(**單選**),底下「Add Host…」(`ios/src/PurrdrFeatures/TopNavigationView.swift:495-518`)。
- 值是全 app 共用的 `currentHost: HostSelection?`(`nil` 是所有主機),存本機;選某台時同時變成選取中主機;流量 tab 與新增聊天的預設也讀它(`MergedAgentListModel.swift:108-123`;`ios/GLOSSARY.md:44-46`)。
- 篩選某台時圖示有小圓點,VoiceOver 念「Showing: 名稱」(`ios/src/PurrdrFeatures/TopBarModel.swift:37-64`)。
- 頂列規格:聊天 tab 是 [電腦圖示｜＋] 加 `searchable`(`TopBarModel.swift:27-34`);只用系統元件、不自畫(`ios/AGENTS.md`「共用頂列與共用頁面」)。

### 2.4 排序與搜尋

- **使用者不能選排序**。順序由主機順序 → Workspace 順序 → Tab 順序決定;急迫度(需要你 > 工作中 > 完成 > 閒置)只用在頭像狀態與「需要你」段落(`ios/src/PurrdrAgentFeatures/AgentListProjection.swift:162-169`)。
- 搜尋比對主機名稱、Workspace、Tab 名稱與 Agent 標題;主機或 Workspace 符合就整段保留(`SpacesProjection.swift:138-157`;`DESIGN.md:218`)。
- 排序可用的時間:代表 Agent 的 `AgentRow.Time`,工作中是 `.now`、否則是最後一則訊息時間(`ios/src/PurrdrAgentFeatures/AgentListModel.swift:340-345`)。**只有終端機的 Tab 沒有時間**,「最近活動」排序要決定它們放哪(建議放最後)。

### 2.5 約束

- 頂列只用系統元件(大標題、`ToolbarItemGroup`、`searchable`),不自畫、不隱藏系統導覽列(`AGENTS.md`;`SystemTopBarUsageTests` 守門)。
- 畫面文字給不熟悉技術的人看(`AGENTS.md`「專案性質」最後一條)。
- 狀態顏色只上在符號與圓點,系統橙不承載文字(`DESIGN.md:121`)。
- 支援到 AX5 不截斷、觸控目標 ≥ 44pt(`DESIGN.md:105,250`)。
- iPad:聊天 tab 是兩欄,列表欄寬 320–460pt(理想 380),列是選取並持續高亮(`DESIGN.md:172`)。

---

## 3. HIG 規範重點

- **排序用 pull-down button**:「A Sort button could use a menu to let people select an attribute on which to sort.」(Pull-down buttons › Best practices)。互斥選項而非指令時用 pop-up button:「If you need to provide a list of mutually exclusive choices that aren't commands, use a pop-up button instead.」——SwiftUI 的 `Picker`(`.menu` 樣式)放進 `Menu` 就是這種帶勾選的互斥選項。
- **選單至少三項才值得**:「listing a minimum of three items can help the interaction feel worthwhile」(Pull-down buttons)。四種排序符合。
- **勾選表示目前值**:「Consider using a checkmark to show that an attribute is currently in effect.」(Menus › Toggled items)。
- **選單分組用分隔線**:「To help people visually distinguish such groups, use a separator.」(Menus)。
- **子選單最多一層、超過五項考慮另開**(Menus,`apple-hig-drover-chat.md` §9)。
- **工具列群組最多三個**:「In general, aim for a maximum of three.」(Toolbars,`apple-hig-drover-chat.md` §6.1)。
- **搜尋預設大範圍、再讓人縮小**:「Default to a broader scope and let people refine it as they need.」;scope bar 用在「clearly defined search categories」;token「filter by common search terms or items」並建議搭配搜尋建議(Search fields › Scope bars and tokens)。
- **列文字要精簡;中間省略能保留頭尾**:「Sometimes, an ellipsis in the middle of text can make an item easier to distinguish…」(Lists and tables,`apple-hig-drover-chat.md` §7)。
- **大字級少截斷、可改堆疊**:「Keep text truncation to a minimum as font size increases.」「consider using a stacked layout where text appears above secondary items.」(Typography,`apple-hig-drover-chat.md` §4.2)。
- **grouped style 用標題與間距分組**(Lists and tables,`apple-hig-drover-chat.md` §7)。

---

## 4. 三個方案共用的決定

### 4.1 排序選項(四種)

| 排序 | 規則 | 備註 |
| --- | --- | --- |
| **需要你優先**(建議預設) | 依急迫度 需要你 > 工作中 > 完成 > 閒置(`AgentListProjection.urgencyOrder`),同級再依最近活動 | 取代現在獨立的「需要你」段落;與 DESIGN.md:8「依需要你／工作中／閒置分 section」原意一致 |
| 最近活動 | `AgentRow.Time` 新到舊,工作中(`.now`)最前;沒有時間的終端機列放最後 | t3code 的預設(`settings.ts:90`) |
| 主機 | 主機清單順序 → Workspace 順序 → Tab 順序 | 等於現在的順序,給習慣舊版的人 |
| 名稱 | Tab 名稱(本地化比較,`localizedStandardCompare`) | 「Tab N」這類預設名稱照字面排 |

- 排序存本機(與目前主機一樣),不同步。t3code 每次開 app 重設(`home-list-options.ts:53`),但 Purrdr 使用者是非技術者,選了又被重設較容易困惑,所以建議保存。
- 「需要你」的「剛剛」標記仍掛在最新轉變那一列(`NeedsYouSection.isJustNow`)。

### 4.2 主機篩選

- **預設「所有主機」,單選**,沿用 `currentHost`(GLOSSARY「目前主機」)。理由:t3code 也是單選(`ThreadListFilters.tsx:35-63`);多選會讓「目前主機」不再是一個值,流量 tab、新增聊天預設、選取中主機的連動都要重新定義,超出這次範圍。
- 只有一台主機,或已篩選成一台時,**列上不畫主機欄位**(照 t3code `HomeScreen.tsx:545-549` 的規則),省下寬度;VoiceOver 也不念主機。
- 篩選某台時沿用電腦圖示的小圓點。

### 4.3 四個欄位的縮寫規則(共用基準)

| 欄位 | 一般字級 | 截斷方式 | 縮寫 |
| --- | --- | --- | --- |
| Tab 名稱 | 1 行,主要色 | 尾端省略 | 不縮寫;它是列的主角,最後才被擠 |
| 主機 | 最多約 12 字元寬(390pt 下約 90pt) | 尾端省略 | 新增 `HostConfiguration` 的「簡稱」不在這次範圍;先用名稱截斷 |
| Workspace | 最多約 16 字元寬 | **中間省略**(`weather-…-app`,HIG Lists 的建議,repo 名稱頭尾都有意義) | 不縮寫 |
| Agent 名稱 | 短名:Claude Code →「Claude」、Codex、Antigravity →「Antigravity」 | 空間不夠時退成只剩頭像字母 | 需要在 `AgentPresentation` 加 `shortName`(`AgentProfile.swift:239-249` 目前只有 `displayName`) |

**被擠時的放棄順序**(先犧牲的在前):預覽行 → Agent 名稱退成只剩頭像 → Workspace 中間省略 → 主機尾端省略 → Tab 名稱尾端省略。狀態與時間不放棄。

**AX 字級**:一律不截斷(沿用 `ChatRowContent.lineLimit(accessibilitySize:)`),欄位改成上下堆疊,一欄一行。

### 4.4 VoiceOver 句子(三案共用)

建議改成:**Tab 名稱、狀態、主機、Workspace、Agent 名稱、離開期間、預覽、時間、用量**。狀態提前是學 t3code(標題後緊接狀態,`threadListV2.ts:309-316`);主機與 Workspace 因為不再有段落標題可跳,必須念進句子。單一主機時省略主機。

### 4.5 失去段落標題後要搬家的東西

- 「在此新增聊天」與 Workspace 動作(重新命名、新 worktree、關閉、版面圖)目前在段落標題長按(`SpacesListView.swift:40-46`)。A、B 方案沒有 Workspace 標題 → 全部改由**列的長按選單**提供(已有 `workspaceActionsMenu`),新增聊天的「＋」選單也要能選 Workspace。C 方案的主機標題可以掛「在這台主機新增聊天」,但 Workspace 動作同樣移到列。
- UI 測試有 15 處用 `spaces.section.` 識別碼(`grep` 結果),要改。

---

## 5. 方案 A:兩行式,主機與 Workspace 在副標(t3code mobile 最接近)

### 5.1 線框(iPhone 390pt,排序「需要你優先」,所有主機)

```
┌──────────────────────────────────────────┐
│ 聊天                     [🖥 ⇅ ｜ ＋]    │  ← 大標題;電腦圖示選單含主機與排序
│ ┌──────────────────────────────────────┐ │
│ │🔍 搜尋聊天、Workspace、主機           │ │  ← searchable,下拉才出現
│ └──────────────────────────────────────┘ │
├──────────────────────────────────────────┤
│ ┌──┐ CSV export                    2 分鐘 │
│ │C ●│ 🖥 Studio Mac · ledger      Claude  │  ← ● 橙:需要你
│ └──┘ Waiting for your input              │
├──────────────────────────────────────────┤
│ ┌──┐ Fix login bug                 1 小時 │
│ │A ●│ ☁ Build Box · weather-app  Antigrav…│  ← ● 橙:需要你
│ └──┘ 要不要我把 token 存進 Keychain?     │
├──────────────────────────────────────────┤
│ ┌──┐ Release notes                   現在 │
│ │X ●│ 🖥 Studio Mac · notes        Codex  │  ← ● 主色:工作中
│ └──┘ 正在整理 0.58 的變更…               │
├──────────────────────────────────────────┤
│ ┌──┐ Deploy script                  09:12 │
│ │C ○│ 🏠 Home PC · infra          Claude  │  ← ○ 空心:完成、已讀
│ └──┘ You: 再跑一次 smoke test            │
├──────────────────────────────────────────┤
│ ┌──┐ Tab 2                          昨天 │
│ │X ○│ ☁ Build Box · weather-…-app  Codex │  ← Workspace 中間省略
│ └──┘ 已完成重構,測試全過                  │
└──────────────────────────────────────────┘
```

- 第 1 行:Tab 名稱(`headline`)……時間。
- 第 2 行(新):主機圖示(16pt,`HostIconBadge` 縮小)+ 主機名稱 · Workspace(`subheadline`,次要色)……Agent 短名(`footnote`,次要色)。session 標題與「離開期間」小標籤移到第 3 行開頭,或與 Tab 名稱相同時省略(現在就有這規則)。
- 第 3 行:預覽(不變)。
- 段落:排序選「需要你優先」時分「需要你／工作中／其他」三段(grouped list 的段落標題,不帶主機);其他排序是單一段落。

### 5.2 篩選與排序的位置

電腦圖示選單(`CurrentHostMenu`)改成兩節,中間分隔線:

```
主機            ← Picker(.inline)
 ✓ 所有主機
   Studio Mac
   Build Box
   Home PC
─────────
排序            ← Picker(.inline)
 ✓ 需要你優先
   最近活動
   主機
   名稱
─────────
 ＋ 新增主機…
```

- 圖示不變(`TopBarSpec` 的 [電腦｜＋] 不變),只加選單內容。篩選主機時沿用小圓點;排序不是預設時**不加**記號(避免兩種意義的圓點)。
- 缺點:電腦圖示裡藏排序,可發現性差(HIG Pull-down「More button … can also hinder discoverability」同理)。

### 5.3 欄位與縮寫

- 第 2 行寬度分配(390pt、扣掉頭像與內距約 280pt):主機最多 ~90pt、Workspace 最多 ~120pt、Agent 短名最多 ~70pt(對照 t3code 的 140pt 上限,手機較窄所以減半)。
- 被擠時:Agent 短名先消失(頭像字母還在)→ Workspace 中間省略 → 主機尾端省略。
- **AX 字級**:第 2 行拆成兩行——「🖥 Studio Mac · ledger」一行、「Claude」一行;全部不截斷。頭像照現行規則垂直置中。

### 5.4 評估

| 項目 | 說明 |
| --- | --- |
| 優點 | 四個欄位都清楚可見;與現在的三層列高度相同(~101pt),使用者熟悉;與 t3code mobile 的「標題+時間 / environment … provider」幾乎一樣,有現成參考 |
| 缺點 | 一屏約 6–7 列,和現在一樣不密;第 2 行塞三個欄位,主機名稱長時很快截斷 |
| 掃讀 | 眼睛先看 Tab 名稱,第 2 行固定位置找主機;找特定主機要靠篩選 |
| 改動量 | 中:`ChatRowContent`(新 `Line.context(host:workspace:agent:)`)、`ChatRowView`(第 2 行版面與 AX 堆疊)、`SpacesProjection`(新的扁平投影 + 排序)、`MergedAgentListModel`(排序值、`ProjectionKey` 加排序)、`SpacesListView`(段落改狀態段)、`CurrentHostMenu`(加排序節)、`NeedsYouSection`(併入「需要你優先」)、`AgentPresentation.shortName`、字串、DESIGN.md、測試 |
| VoiceOver | 句子變長一點(多主機、Workspace、Agent);少了「主機 · Workspace」標題可以用 rotor 跳,改用狀態段落標題跳 |
| iPad 兩欄 | 380pt 欄寬與 iPhone 差不多,版面相同;460pt 時第 2 行不太需要截斷 |

---

## 6. 方案 B:單行密集,主機用前綴標籤

### 6.1 線框(iPhone 390pt,排序「最近活動」,所有主機)

```
┌──────────────────────────────────────────┐
│ 聊天                   [🖥 ｜ ⇅ ｜ ＋]   │  ← 排序獨立成一顆 pull-down
│ 🔍 搜尋聊天、Workspace、主機   [Studio×] │  ← 可選:主機也能當搜尋 token
├──────────────────────────────────────────┤
│[X●] [Studio] notes › Release notes   現在 │  ← ● 主色:工作中
│     Codex · 正在整理 0.58 的變更…         │
├──────────────────────────────────────────┤
│[C●] [Studio] ledger › CSV export    2 分 │  ← ● 橙:需要你
│     Claude · Waiting for your input      │
├──────────────────────────────────────────┤
│[A●] [Build] weather-app › Fix log… 1 小時│  ← Tab 名稱尾端省略
│     Antigravity · 要不要把 token 存進…    │
├──────────────────────────────────────────┤
│[C○] [Home] infra › Deploy script   09:12 │  ← ○ 完成、已讀
│     Claude · You: 再跑一次 smoke test     │
├──────────────────────────────────────────┤
│[X○] [Build] weather-…-app › Tab 2   昨天 │  ← Workspace 中間省略
│     Codex · 已完成重構,測試全過           │
└──────────────────────────────────────────┘
```

一列約 56–60pt(現在約 101pt)。

- 第 1 行:**主機標籤**(灰底圓角小膠囊,`.fill.tertiary`,內文主要色,與現在「離開期間」標籤同樣式,`ChatRowView.swift:67-75`)+ Workspace › Tab 名稱(`headline`)……時間。
- 第 2 行:Agent 短名 · 預覽(`footnote`,次要色,1 行)。
- 頭像縮成 32pt(現在 48pt)。沒有 session 標題行。
- 不分段(單一 grouped section);「需要你優先」排序時也不分段,只靠頭像橙點與排序位置。

### 6.2 篩選與排序的位置

- 頂列變成三個項目:[電腦圖示(主機 Picker)｜排序 `arrow.up.arrow.down` pull-down｜＋]。符合 HIG「Sort button」與工具列最多三群組。需要改 `TopBarSpec`(加一種 `Controls`)與 `TopBarContent`。
- 排序選單:`Picker` 四項勾選(需要你優先、最近活動、主機、名稱)。非預設排序時不換成帶圓框的符號(HIG Toolbars「Prefer system-provided symbols without borders」),只用 VoiceOver 標籤「排序:最近活動」說明。
- 可選加分:`searchable(text:tokens:)` 讓主機成為搜尋 token,輸入「Stu」時建議「主機:Studio Mac」(HIG Search fields 建議 token 搭配建議)。這是第二個主機篩選入口,要確認它和「目前主機」是否同一個值,否則會有兩套篩選;**建議 token 只作用於這次搜尋,不改目前主機**。

### 6.3 欄位與縮寫

- 主機標籤:取主機名稱第一個詞(以空白、`-`、`'s` 切),最多 8 字元(「Studio Mac」→「Studio」,「Ray's MacBook Pro」→「MacBook」需要規則處理所有格,或直接截斷「Ray's M…」)。**規則容易出怪結果**,較穩的做法是在主機設定加「簡稱」欄位(預設取第一個詞)。
- Workspace › Tab:同一行,Workspace 先中間省略到 ~12 字元,再輪到 Tab 名稱尾端省略。
- Agent:第 2 行開頭的短名;空間不夠時整個第 2 行省略成只剩預覽,Agent 由頭像字母表示。
- **AX 字級**:單行無法成立,改成四行堆疊——主機標籤一行、Workspace 一行、Tab 名稱一行、Agent · 時間一行;頭像移到第一行左邊、不再垂直置中。等於在 AX 時變成另一個版面,要多一套測試。

### 6.4 評估

| 項目 | 說明 |
| --- | --- |
| 優點 | 最密,一屏約 11–12 列;主機標籤位置固定、一眼可掃;排序按鈕獨立、好找 |
| 缺點 | 少了 session 標題與完整預覽,資訊量最低;主機簡稱需要新規則或新欄位;一般字級與 AX 字級是兩套版面;頭像縮小違反 DESIGN.md:186 定案的 48pt |
| 掃讀 | 主機最好找(左側固定位置的標籤);但同一行塞 Workspace 與 Tab,長名稱時兩者都被截 |
| 改動量 | 大:除 A 的檔案外,`TopBarModel`(`TopBarSpec.Controls` 新形狀)、`TopBarViews`、主機簡稱(可能動 `HostConfiguration` 與同步 wire 型別 `SyncedHost`——若做成新欄位)、`AgentStatusAvatar` 尺寸、AX 專屬版面、`SystemTopBarUsageTests` 確認仍是系統元件 |
| VoiceOver | 主機標籤是裝飾(`accessibilityHidden`),主機名稱由列句子念全名 |
| iPad 兩欄 | 380pt 下效果最好(密度高的側欄是 iPad 常見樣式);460pt 時 Tab 名稱幾乎不截 |

---

## 7. 方案 C:主機是可摺疊的分組標題,仍是同一個列表

### 7.1 線框(iPhone 390pt,所有主機,排序「需要你優先」)

```
┌──────────────────────────────────────────┐
│ 聊天                     [🖥 ⇅ ｜ ＋]    │
├──────────────────────────────────────────┤
│ ⚠ 2 個聊天需要你                          │  ← 跨主機段落(保留現有 #531)
│ ┌──┐ CSV export                    2 分鐘 │
│ │C ●│ Studio Mac · ledger · Claude        │  ← 這段的列要寫主機
│ └──┘                                     │
│ ┌──┐ Fix login bug                 1 小時 │
│ │A ●│ Build Box · weather-app · Antigrav…  │
│ └──┘                                     │
├──────────────────────────────────────────┤
│ 🖥 Studio Mac                    3   ⌄   │  ← 主機標題,可摺疊;數字=聊天數
│ ┌──┐ Release notes                   現在 │
│ │X ●│ notes · Codex                       │  ← 主機在標題,列只寫 Workspace · Agent
│ └──┘ 正在整理 0.58 的變更…               │
│ ┌──┐ CSV export                    2 分鐘 │
│ │C ●│ ledger · Claude                     │
│ └──┘ Waiting for your input              │
├──────────────────────────────────────────┤
│ 🏠 Home PC                        1   ⌄   │
│ ┌──┐ Deploy script                  09:12 │
│ │C ○│ infra · Claude                      │
│ └──┘ You: 再跑一次 smoke test            │
├──────────────────────────────────────────┤
│ ☁ Build Box  連不上                2   ›  │  ← 已摺疊
└──────────────────────────────────────────┘
```

- 系統 `Section(isExpanded:)`(iOS 17 起)做摺疊,標題是主機圖示、名稱、聊天數(數字是分組資訊,不是徽章;DESIGN.md:223 禁的是導覽入口與工具列旁的數字徽章,這裡要再跟使用者確認)。
- 段內**不再依 Workspace 分段**:所有 Workspace 的 Tab 依所選排序混排,Workspace 寫在列的第 2 行。
- 摺疊狀態存本機,每台主機一個。

### 7.2 篩選與排序的位置

- 與 A 相同:電腦圖示選單兩節(主機、排序)。
- 排序選「主機」時與分組重複,所以 C 的排序選項改成三個:需要你優先、最近活動、名稱(都是**段內**排序);主機之間的順序固定是主機清單順序(現行規則)。
- 主機篩選選了一台:只剩一段,標題仍在(提示正在看哪台)。

### 7.3 欄位與縮寫

- 主機:段落標題,完整名稱,可折行(上限 accessibility1,沿用 `SpacesListView.swift:149-150`)。列上不重複寫主機,只有「需要你」段落與搜尋結果(跨主機)的列寫。
- 第 2 行:Workspace · Agent 短名,Workspace 中間省略到 ~20 字元(主機不佔位,空間比 A 寬)。
- **AX 字級**:Workspace 與 Agent 各一行。段落標題放大上限 accessibility1。

### 7.4 評估

| 項目 | 說明 |
| --- | --- |
| 優點 | 改動最小(現行段落從「主機 · Workspace」改成「主機」);主機名稱不截斷;多台主機時可以把不在意的整台收起來;連不上的主機在標題直接標示 |
| 缺點 | **不完全符合「每列都顯示主機」**——主機在標題、不在列上(標題會跟著捲動,但捲到段落中間時只看得到下一段標題);與 t3code 的「主機只是欄位」方向相反,比較像 t3code 被預設關掉的 Boring sidebar(`thread-sidebar.md:47-49`);「最近活動」排序只在段內有效,無法看出「全部主機裡最新的是哪個」 |
| 掃讀 | 依主機找最快;跨主機比較(誰最新、誰需要你)要靠頂端的「需要你」段落 |
| 改動量 | 小到中:`SpacesProjection`(分段鍵從 host+workspace 改成 host,段內排序)、`SpacesSectionHeader`(拿掉 Workspace、加摺疊與數字)、`ChatRowContent`(第 2 行加 Workspace · Agent)、`CurrentHostMenu`(加排序)、摺疊狀態的本機存放、Workspace 標題動作搬到列 |
| VoiceOver | 主機標題仍是 header,可用 rotor 跳主機;列句子不念主機(「需要你」段落的列例外) |
| iPad 兩欄 | 與現在幾乎相同;摺疊在寬欄也好用 |

---

## 8. 推薦

**推薦方案 A**(兩行式,主機與 Workspace 在副標,預設排序「需要你優先」、主機單選篩選沿用「目前主機」)。

理由:

1. **最符合需求**:每列都看得到四個欄位,主機真的變成列的一部分——這是 t3code 的核心做法(單一列表、environment 是列底行的一個欄位、只在多台主機時出現,`HomeScreen.tsx:545-549`;`threadRowLayout.ts:106-113`)。C 把主機留在標題,方向相反。
2. **不推翻已定案的列版型**:A 保留 48pt 頭像、三層列與 AX 堆疊規則(DESIGN.md:186),只把第 2 行換成「主機 · Workspace … Agent」;B 要縮頭像、做兩套版面、加主機簡稱規則。
3. **頂列不變**:排序放進電腦圖示選單,`TopBarSpec` 不用加新形狀,`SystemTopBarUsageTests` 不受影響。若使用者覺得排序太難找,再升級成 B 的獨立排序鈕,成本只在頂列。
4. **「需要你優先」當預設**,同時取代現在重複出現的「需要你」段落(列不再出現兩次),符合 DESIGN.md:8「依需要你／工作中／閒置分 section」的原始方向。

需要使用者決定的點:

- 主機篩選維持單選(建議)還是改多選(會改 GLOSSARY「目前主機」的定義)。
- 排序要不要存本機(建議存;t3code 不存)。
- Agent 短名清單(Claude Code 縮成「Claude」可以嗎)。
- 「在此新增聊天」搬到哪裡(列長按選單,或新增聊天流程裡選 Workspace)。
