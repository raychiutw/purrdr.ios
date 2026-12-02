import Foundation

/// 事件日誌的訊息 JSON(格式見 protocol/claude-transcript-cases.json 的 messageFormat)換成 `TranscriptMessage`。
public enum JournalMessageDecoder {
    /// 看不懂(不是物件、沒有 id 或 role)回 `nil`。
    public static func decode(_ json: String) -> TranscriptMessage? { nil }
}
