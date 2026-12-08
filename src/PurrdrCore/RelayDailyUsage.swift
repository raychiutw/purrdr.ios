import Foundation

/// 用量到哪個程度(#981):畫面據此決定提示的顏色與文字。
public enum RelayUsageLevel: Sendable, Equatable {
    case normal
    /// 接近上限(今日訊息數 80% 以上;主機只差一台裝置)。
    case nearLimit
    /// 已經用完。
    case exhausted
}

/// 中繼模式今天的用量(#981,spec #891):每個會員每個 UTC 日有訊息數上限,後台於 UTC 0:00 歸零。
/// 只有數字與時間,顯示文字在 Features。
public struct RelayDailyUsage: Sendable, Equatable {
    /// 今日訊息數上限。
    public var limit: Int
    /// 今日已用的訊息數。
    public var used: Int
    /// 下次歸零的時間(UTC 0:00 那一刻;顯示時換算成手機時區)。
    public var resetsAt: Date
    /// 每台已中繼配對的主機。
    public var hosts: [RelayHostUsage]

    public init(limit: Int, used: Int, resetsAt: Date, hosts: [RelayHostUsage]) {
        self.limit = limit
        self.used = used
        self.resetsAt = resetsAt
        self.hosts = hosts
    }

    /// 80% 起算接近上限;上限為 0 或已用完是用完。
    public var level: RelayUsageLevel {
        if used >= limit { return .exhausted }
        // 80% 起算;用 128 位元整數,後台給極大值也不會溢位。
        if Int128(used) * 5 >= Int128(limit) * 4 { return .nearLimit }
        return .normal
    }
}

/// 一台已中繼配對的主機目前連線中的 app 裝置數與上限。
public struct RelayHostUsage: Sendable, Equatable {
    /// 主機名稱;沒取名是 `nil`。
    public var name: String?
    public var devices: Int
    public var deviceLimit: Int

    public init(name: String?, devices: Int, deviceLimit: Int) {
        self.name = name
        self.devices = devices
        self.deviceLimit = deviceLimit
    }

    /// 滿了是用完(新的裝置連不上);只差一台是接近。
    public var level: RelayUsageLevel {
        if devices >= deviceLimit { return .exhausted }
        if devices + 1 == deviceLimit { return .nearLimit }
        return .normal
    }
}
