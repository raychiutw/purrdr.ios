import Foundation

/// 上傳到主機的圖片檔名(行為規格 F7):只允許 `[A-Za-z0-9-]+\.(jpg|png)`。
///
/// 檔名會原樣交給主機腳本、也會出現在 prompt 裡，所以在 app 端就擋掉其他字元。
public struct UploadFileName: Hashable, Sendable {
    public let value: String

    public init?(_ value: String) {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, ["jpg", "png"].contains(parts[1]), !parts[0].isEmpty, parts[0].allSatisfy(allowed.contains) else {
            return nil
        }
        self.value = value
    }

    /// `<時間(毫秒)base36>-<8 個 base36 亂數>.jpg`。
    public static func make(date: Date, random: inout some RandomNumberGenerator) -> UploadFileName {
        let digits = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        let millis = Int64(max(0, date.timeIntervalSince1970 * 1000))
        let suffix = String((0..<8).map { _ in digits[Int.random(in: 0..<36, using: &random)] })
        return UploadFileName("\(String(millis, radix: 36))-\(suffix).jpg")!
    }
}

/// 圖片上傳的限制。
public enum ImageUploadLimit {
    /// 單張上限，以使用者挑的原始圖片判斷(`ConversationModel.addImages`)。
    public static let maximumSize = 20 * 1024 * 1024
}
