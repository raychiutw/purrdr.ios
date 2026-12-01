import Foundation

/// 程式碼區塊能不能預覽成 HTML(#772):語言是 html／htm、有內容、不超過大小上限。純邏輯。
public enum HTMLPreviewEligibility {
    /// 預覽內容的 UTF-8 位元組上限,避免超大頁面卡住 WebView。
    public static let maximumUTF8Bytes = 1_000_000

    public static func canPreview(language: String?, code: String) -> Bool {
        guard let language else { return false }
        let normalized = language.trimmingCharacters(in: .whitespaces).lowercased()
        guard normalized == "html" || normalized == "htm" else { return false }
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return code.utf8.count <= maximumUTF8Bytes
    }
}
