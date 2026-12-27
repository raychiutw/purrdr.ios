import Foundation

/// 主機記到的當日中繼用量(`relay.status` 的 `usage_date`、`messages_received_today`、`messages_sent_today`,purrdr.host#333)。
public struct RelayUsage: Equatable, Sendable {
    /// 用量的日期(UTC,`YYYY-MM-DD`);主機依這個日期歸零。
    public let date: String
    /// 今天經中繼收到的訊息數(app 送來、經中繼服務轉給主機的)。
    public let messagesReceived: Int
    /// 今天主機送出的訊息數。
    public let messagesSent: Int

    public init(date: String, messagesReceived: Int, messagesSent: Int) {
        self.date = date
        self.messagesReceived = max(0, messagesReceived)
        self.messagesSent = max(0, messagesSent)
    }

    /// 估算的 Cloudflare 入站 WebSocket 訊息數:主機送出的與 app 送出的都進中繼服務(Worker),所以兩個方向相加。
    public var estimatedInboundMessages: Int { messagesReceived + messagesSent }

    /// 下一次換日(UTC 午夜),主機的計數與 Cloudflare 免費額度都在這時重新計算。
    public static func nextReset(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar.startOfDay(for: date).addingTimeInterval(86_400)
    }

    /// 日期字串用 UTC(與主機歸零的時區一致)。
    public static func utcDateString(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// Cloudflare 免費方案對中繼服務(Durable Object)的每日額度:100,000 requests,入站 WebSocket 訊息 20 則算 1 個 request。
public enum RelayFreeTier {
    public static let dailyRequests = 100_000
    public static let inboundMessagesPerRequest = 20
    public static let dailyInboundMessages = dailyRequests * inboundMessagesPerRequest
    /// 用量達到這個比例就提醒。
    public static let warningFraction = 0.8
}
