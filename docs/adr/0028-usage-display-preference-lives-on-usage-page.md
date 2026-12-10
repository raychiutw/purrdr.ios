# ADR-0028:「已用／剩餘」偏好放在所有主機用量頁,詞彙分「開啟用量讀取」與「用量顯示」

日期:2026-12-08
狀態:已決定(spec #1144 的 P3,票 #1147;使用者 2026-12-08 以「都做」採用稽核建議)。補充 ADR-0023、ADR-0025;不改它們的決策。

## 背景

設定動線稽核(`docs/research/settings-flow-audit.md`,D4、D8、D9、W1、W3、W6)發現用量相關的設定與詞彙散落:

- 「已用／剩餘」放在設定 > 一般 > 聊天與輸入,但它與輸入無關,影響的是主機首頁、所有主機用量頁、聊天面板與頂列用量環(W3)。HIG〈Settings〉:task-specific 的選項優先放在用到它的畫面,別進設定區。
- 「用量顯示」同時是兩件事:上面這個顯示偏好,以及主機首頁的「開啟用量顯示」(同意 Purrdr 修改主機以讀取方案用量)(D4)。
- 聊天列表的 Context 小環永遠顯示「已用」,與面板、頂列環跟著偏好走的行為相反(W1)。
- 用量週期名稱有三套:圓環卡「5 小時／每週」、頂列環「Current Session／Weekly Limit」、文件寫「7 天」(D9)。
- 帳號層級的「今日推播上限」在每台主機的通知區各畫一次(D8)。
- 所有主機用量頁的空狀態只寫「下拉再查」,不說原因與下一步(W6)。

## 決策

- **偏好搬家**:「已用／剩餘」從設定 tab 移除,改成**所有主機用量頁頂**的分段選擇(`crossHostUsage.display`),直接寫全 app 共用的 `UsageDisplaySetting`(存在 `PlanUsageModel.Display.storageKey`,key 與預設「已用」不變,既有使用者的選擇保留)。切換立即反映在主機首頁用量區、聊天面板、頂列用量環與聊天列表小環。`SettingsModel.planUsageDisplay` 刪除。不另做圓環卡上的就地選單:一個偏好一個入口。
- **詞彙分兩詞**(GLOSSARY「方案用量」更新):
  - **開啟用量讀取**:使用者同意 Purrdr 在主機上安裝讀取方案用量所需的設定(原「開啟用量顯示」)。
  - **用量顯示**:只指「已用／剩餘」這個顯示偏好。
- **Context 小環跟偏好**:聊天列表的 `ContextMeter` 讀同一份 `UsageDisplaySetting`,與面板、頂列環一致。(已被 ADR-0032 後續決定取代:#1255 起聊天列沒有 Context 小環,`ContextMeter` 已刪除,面板與頂列環仍跟偏好。)
- **週期名稱一組**:頂列環與 VoiceOver 沿用圓環卡的 `PlanUsage.Period.Kind.name`(「5 Hours」「Weekly」,繁中「5 小時」「每週」),不再另有 Current Session、Weekly Limit。
- **今日推播上限只在帳號頁**(帳號層級資料不掛在每台主機):放在帳號頁「通知裝置」區,主機通知區拿掉。「每日上限」推播的落點本來就是帳號頁(`PushDestination.accountNotifications`),所以點了就看到數字。
- **空狀態給下一步**:所有主機用量頁沒有資料時寫明「先到主機頁開啟用量讀取」。

## 考慮過但不採用

- **留在設定、只改名**:仍違反 HIG 的 task-specific 規則,使用者還是要先猜它在哪。
- **獨立的「用量」一般分類**:為一個二選一偏好多一個設定頁,且設定根頁已有「所有主機用量」。
- **每個圓環卡上放就地選單**:同一偏好多處可改,狀態來源不單一。
- **今日上限放設定 > 通知**:與「通知裝置只有帳號頁一個入口」(P5)方向相反,且推播落點已是帳號頁。

## 後果

- UI 測試識別碼 `settings.planUsageDisplay` 刪除(`SettingsUITests` 的清單要拿掉);新增 `crossHostUsage.display`。
- AGENTS、DESIGN 中「用量顯示在聊天與輸入」的敘述同步改。
- 字串 `Usage Display`、`Turn On Usage Display` 改名;`scripts/strings.sh` 與 zh-Hant 同步。
