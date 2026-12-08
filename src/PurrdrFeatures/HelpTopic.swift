import Foundation

/// 說明主題目錄(#1153、spec #1152):設定畫面預設不放說明文字,真的必要的說明收在這裡,
/// 由列尾的「!」鈕(`HelpInfoButton`)開出單一路徑的說明頁(`HelpSheet`)。
///
/// 保留準則(DESIGN.md「說明文字與『!』鈕」)——只有三種文字會留下,其餘一律移除並記進 `docs/research/settings-removed-copy.md`:
/// (a) 不讀就可能做錯事或遺失資料(破壞性動作、權限、隱私、費用)→ 進這份目錄;
/// (b) 法規或 App Review 必須就地揭露的內容(例如 Plus 訂閱條款)→ **原位保留,不進目錄**;
/// (c) 使用者要到主機上做的步驟(一步一句加可拷貝指令)→ **原位保留,不進目錄**。
///
/// 英文是 key,繁體中文在 String Catalog。新增主題:加一個 case、標題與內容,畫面用 `HelpInfoButton(topic:)`,
/// 再跑 `scripts/strings.sh sync` 補 zh-Hant;`HelpTopicCatalogTests` 擋缺翻譯與沒人用的孤兒主題。
enum HelpTopic: String, CaseIterable, Identifiable {
    case usageDisplay

    var id: String { rawValue }

    /// 說明頁標題,也是「!」鈕 VoiceOver 名稱裡的主題。
    var title: LocalizedStringResource {
        switch self {
        case .usageDisplay: "Plan Usage"
        }
    }

    /// 說明頁內容,一段一句,不寫技術名詞與原理。
    var paragraphs: [LocalizedStringResource] {
        switch self {
        case .usageDisplay: [
            "Plan usage is read from your host. It shows how much of your Agent plan you have used.",
            "Checking it doesn’t use any of your tokens.",
            "Pull down to check again.",
        ]
        }
    }
}
