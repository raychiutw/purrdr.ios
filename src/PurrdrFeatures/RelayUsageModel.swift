import Foundation
import Observation
import PurrdrCore

/// 中繼用量(purrdr.ios#1332、purrdr.host#329):每台主機今日的收送訊息數,以及同一個中繼服務底下這支手機知道的主機加總,
/// 對照 Cloudflare 免費額度(每天約 200 萬則入站訊息,見 `RelayFreeTier`)。
///
/// 估算:主機送出的與 app 送出的訊息都進中繼服務,主機記的「收到」就是 app 經中繼轉來的,所以兩個方向相加。
/// 只加總這支手機有的主機,其他手機的主機也用同一個中繼服務時實際用量更高。
@MainActor
@Observable
public final class RelayUsageModel {
    /// 一台要讀用量的主機。`relayURL` 是配對時記下的中繼服務網址,沒有就不歸到任何服務。
    public struct Source {
        public var hostID: UUID
        public var hostName: String
        public var relayURL: String?
        public var reader: any HostRelayStatusReading

        public init(hostID: UUID, hostName: String, relayURL: String?, reader: any HostRelayStatusReading) {
            self.hostID = hostID
            self.hostName = hostName
            self.relayURL = relayURL
            self.reader = reader
        }
    }

    /// 一台主機今日的用量(日期不是今天時數字為 0)。
    public struct HostUsage: Equatable, Sendable {
        public var hostName: String
        /// 今天的用量(主機回的日期不是今天時,已歸零)。
        public var today: RelayUsage
        public var connectedApps: Int

        public var messagesReceived: Int { today.messagesReceived }
        public var messagesSent: Int { today.messagesSent }
    }

    public enum Level: Equatable, Sendable {
        case normal
        /// 達到免費額度的 80%。
        case warning
        /// 用滿免費額度。
        case exceeded
    }

    /// 一個中繼服務底下的加總。
    public struct ServiceUsage: Equatable, Identifiable, Sendable {
        public var relayURL: String
        public var hostNames: [String]
        public var estimatedMessages: Int
        /// 這支手機認得的主機每日加總(今天在前),只含至少有一台主機讀到的日子。
        public var dailyTotals: [DailyTotal] = []
        public var id: String { relayURL }

        public struct DailyTotal: Equatable, Identifiable, Sendable {
            public var date: String
            public var estimatedMessages: Int
            public var id: String { date }
        }

        /// 佔免費額度的比例(可超過 1)。
        public var fraction: Double { Double(estimatedMessages) / Double(RelayFreeTier.dailyInboundMessages) }

        public var level: Level {
            if estimatedMessages >= RelayFreeTier.dailyInboundMessages { return .exceeded }
            return fraction >= RelayFreeTier.warningFraction ? .warning : .normal
        }
    }

    /// 某一天的用量;`usage` 為 `nil` 表示那天這支手機沒有讀到(不是 0)。
    public struct DayUsage: Equatable, Identifiable, Sendable {
        public var date: String
        public var usage: RelayUsageDay?
        public var id: String { date }
    }

    /// 畫面列出的一台主機。`history` 是近 30 天(今天在前),沒有讀到的日子 `usage` 為 `nil`。
    public struct HostRow: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var usage: HostUsage
        public var history: [DayUsage] = []
    }

    public private(set) var services: [ServiceUsage] = []
    /// 讀得到用量的主機,依來源順序。
    public private(set) var hostRows: [HostRow] = []
    public private(set) var isLoading = false

    private var hostUsages: [UUID: HostUsage] = [:]
    private var noUsageHosts: Set<UUID> = []
    private let sources: @MainActor () -> [Source]
    private let now: @MainActor () -> Date
    private let log: RelayUsageLog?

    public init(sources: @escaping @MainActor () -> [Source], log: RelayUsageLog? = nil, now: @escaping @MainActor () -> Date = { Date() }) {
        self.sources = sources
        self.log = log
        self.now = now
    }

    /// 清掉這支手機存的每日統計(中繼服務頁的「清除」)。
    public func clearHistory() {
        log?.removeAll()
        hostRows = hostRows.map { HostRow(id: $0.id, usage: $0.usage, history: history(for: $0.id)) }
        services = services.map { var service = $0; service.dailyTotals = []; return service }
    }

    private func history(for hostID: UUID) -> [DayUsage] {
        guard let log else { return [] }
        let byDate = Dictionary(log.days(for: hostID.uuidString).map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        return RelayUsageLog.recentDates(now: now()).map { DayUsage(date: $0, usage: byDate[$0]) }
    }

    /// 有任何中繼服務達到提醒門檻。
    public var hasWarning: Bool { services.contains { $0.level != .normal } }

    /// 這台主機今日的用量;舊版主機沒有用量欄位或讀不到時是 `nil`。
    public func usage(for hostID: UUID) -> HostUsage? { hostUsages[hostID] }

    /// 最近一次讀取成功、但主機沒帶用量欄位(舊版主機服務)。
    public func statusReportedNoUsage(for hostID: UUID) -> Bool { noUsageHosts.contains(hostID) }

    /// 讀每台主機的 `relay.status` 並重新加總;讀不到的主機略過。
    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let today = RelayUsage.utcDateString(for: now())
        var readings: [(source: Source, usage: HostUsage)] = []
        for source in sources() {
            guard let status = try? await source.reader.relayStatus() else { continue }
            guard let usage = status.usage else {
                noUsageHosts.insert(source.hostID)
                continue
            }
            noUsageHosts.remove(source.hostID)
            log?.record(hostID: source.hostID.uuidString, usage: usage)
            let todayUsage = usage.date == today ? usage : RelayUsage(date: today, messagesReceived: 0, messagesSent: 0)
            readings.append((source, HostUsage(hostName: source.hostName, today: todayUsage, connectedApps: status.connectedApps)))
        }
        hostUsages = Dictionary(readings.map { ($0.source.hostID, $0.usage) }, uniquingKeysWith: { _, latest in latest })
        let rows = readings.map { HostRow(id: $0.source.hostID, usage: $0.usage, history: history(for: $0.source.hostID)) }
        hostRows = rows
        services = Self.aggregate(zip(readings, rows).map { ($0.source.relayURL, $0.usage, $1.history) })
    }

    private static func aggregate(_ readings: [(relayURL: String?, usage: HostUsage, history: [DayUsage])]) -> [ServiceUsage] {
        var services: [ServiceUsage] = []
        for (relayURL, usage, history) in readings {
            guard let relayURL, RelayServiceURL.isValid(relayURL) else { continue }
            if let index = services.firstIndex(where: { RelayServiceURL.isSameService($0.relayURL, relayURL) }) {
                services[index].hostNames.append(usage.hostName)
                services[index].estimatedMessages += usage.today.estimatedInboundMessages
                services[index].dailyTotals = merge(services[index].dailyTotals, history)
            } else {
                services.append(
                    ServiceUsage(
                        relayURL: relayURL, hostNames: [usage.hostName], estimatedMessages: usage.today.estimatedInboundMessages,
                        dailyTotals: merge([], history)))
            }
        }
        return services
    }

    private static func merge(_ totals: [ServiceUsage.DailyTotal], _ history: [DayUsage]) -> [ServiceUsage.DailyTotal] {
        var byDate = Dictionary(totals.map { ($0.date, $0.estimatedMessages) }, uniquingKeysWith: { first, _ in first })
        for day in history {
            guard let usage = day.usage else { continue }
            byDate[day.date, default: 0] += usage.estimatedInboundMessages
        }
        return byDate.map { ServiceUsage.DailyTotal(date: $0.key, estimatedMessages: $0.value) }.sorted { $0.date > $1.date }
    }
}

/// 主機詳細頁「中繼用量」列的內容:今天的估算、近 7 天概況與 30 天明細(`history` 今天在前,沒讀到的日子 `usage` 為 `nil`)。
public struct RelayUsageSummary: Equatable, Sendable {
    public var history: [RelayUsageModel.DayUsage]

    public static let recentDays = 7

    public init(days: [RelayUsageDay], now: Date) {
        let byDate = Dictionary(days.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        history = RelayUsageLog.recentDates(now: now).map { RelayUsageModel.DayUsage(date: $0, usage: byDate[$0]) }
    }

    /// 還沒有任何一天的讀取。
    public var isEmpty: Bool { history.allSatisfy { $0.usage == nil } }

    /// 今天的估算訊息數;今天還沒讀到是 `nil`(不是 0)。
    public var todayEstimate: Int? { history.first?.usage?.estimatedInboundMessages }

    /// 近 7 天(含今天)有讀到的日子。
    public var recentDaysWithData: [RelayUsageModel.DayUsage] { history.prefix(Self.recentDays).filter { $0.usage != nil } }

    public struct Bar: Equatable, Identifiable, Sendable {
        public var date: String
        public var estimate: Int?
        public var id: String { date }
    }

    /// 近 7 天的長條資料,最舊在前、今天在最後;沒讀到的日子 `estimate` 為 `nil`。
    public var recentBars: [Bar] {
        history.prefix(Self.recentDays).reversed().map { Bar(date: $0.date, estimate: $0.usage?.estimatedInboundMessages) }
    }

    /// 近 7 天有讀到的日子的每日平均估算(四捨五入);沒有任何一天有資料時是 `nil`。
    public var recentDailyAverage: Int? {
        let days = recentDaysWithData
        guard let total = recentEstimate else { return nil }
        return Int((Double(total) / Double(days.count)).rounded())
    }

    /// 近 7 天已讀到的估算加總;沒有任何一天有資料時是 `nil`。
    public var recentEstimate: Int? {
        let days = recentDaysWithData
        return days.isEmpty ? nil : days.reduce(0) { $0 + ($1.usage?.estimatedInboundMessages ?? 0) }
    }
}

/// 主機詳細頁「中繼用量」列何時顯示。協定沒有專屬的用量能力旗標(`welcome.features` 只有 `relay_mode`),
/// 舊版主機服務的 `relay.status` 不帶 `usage_date`,所以只有「讀取成功但沒帶用量,而且這支手機沒有這台主機的歷史」才隱藏;
/// 讀不到(連不上)不隱藏,因為不知道它支不支援。
public enum RelayUsageRowVisibility {
    public static func isShown(summary: RelayUsageSummary, statusReportedNoUsage: Bool) -> Bool {
        !(statusReportedNoUsage && summary.isEmpty)
    }
}
