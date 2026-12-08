# 設定畫面移除的說明文字(留存清單)

spec #1152、票 #1153(格式與守門)、#1154(逐頁清理)。設定畫面預設不放說明文字;被移除的文案在這裡留存,日後要找得回來。

## 格式

- 一條文案一列,四欄:原文(en)、原文(zh-Hant)、原位置、處置。
- **原文**照 String Catalog 的 key 與 zh-Hant 原樣抄(含格式符號 `%@`),不改寫。
- **原位置**寫「檔名:區塊或識別碼」,例如 `HostUsageSection.swift:用量區 footer`;行號會過期,不寫。
- **處置**只有兩種,`SettingsHelpCopyGuardTests` 會檢查格式:
  - `刪除`:移除、不進說明頁。
  - `進說明頁:<主題>`:改由「!」鈕開出,`<主題>` 是 `HelpTopic` 的 case 名稱(例如 `進說明頁:usageReading`),該主題必須存在。
- 準則 (b) 法規必須就地揭露、(c) 主機上要做的步驟 **原位保留**,不進這份清單,也不進說明頁。保留時在該行寫 `// help:exempt <原因>`。
- 移除文案的同一個 PR 要:把這裡補上、跑 `scripts/strings.sh sync` 清掉不再用的 String Catalog key、把 `SettingsHelpCopyGuardTests.baseline` 對應頁面的數字調低。

## 清單

(票 #1154 逐頁填入。#1153 只建立格式與守門,現況基準見 `SettingsHelpCopyGuardTests.baseline`。)

| 原文(en) | 原文(zh-Hant) | 原位置 | 處置 |
| --- | --- | --- | --- |
