import Foundation

/// 對話紀錄行的小工具:一行 JSON 物件與 ISO 8601 時間。檢查對話紀錄 header、解主機服務訊息共用;不產生訊息(解析在主機服務,ADR-0024)。
package enum TranscriptJSON {
    package static func object(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// ISO 8601(含或不含毫秒)。
    package static func date(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        return try? Date(text, strategy: .iso8601)
    }
}
