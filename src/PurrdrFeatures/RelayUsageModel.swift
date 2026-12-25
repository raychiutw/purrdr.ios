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
        public var id: String { relayURL }

        /// 佔免費額度的比例(可超過 1)。
        public var fraction: Double { Double(estimatedMessages) / Double(RelayFreeTier.dailyInboundMessages) }

        /// 用掉的百分比:一位小數、整數不帶小數;用過但不到 0.1% 寫「<0.1%」,不寫成 0。
        public var usedPercentText: String {
            func text(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0...1))) }
            return fraction > 0 && fraction < 0.001 ? "<" + text(0.001) : text(fraction)
        }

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
        public var hostName: String
        public var relayURL: String?
        /// 最近一次讀到的用量;`nil` 是還沒讀到(`isPending`)或現在讀不到(例如主機離線),仍有先前的記錄可看。
        public var usage: HostUsage?
        /// 還在等這台主機回覆,不能說它離線。
        public var isPending = false
        public var history: [DayUsage] = []

        /// 今天的收到與送出:這次讀到的,讀不到就用今天稍早記下的。
        public var today: RelayUsageChartContent.Counts? {
            if let usage { return .init(received: usage.messagesReceived, sent: usage.messagesSent) }
            return history.first?.usage.map { .init(received: $0.messagesReceived, sent: $0.messagesSent) }
        }
    }

    /// 讀得到用量或有記錄的主機,依來源順序。
    public private(set) var hostRows: [HostRow] = []
    public var services: [ServiceUsage] { Self.aggregate(hostRows) }
    public var isLoading: Bool { reading != nil }

    /// 進行中的讀取:多個頁面共用同一次,離開頁面(呼叫端被取消)不會中斷它。
    private var reading: Task<Void, Never>?
    private var noUsageHosts: Set<UUID> = []
    private var usages: [UUID: HostUsage] = [:]
    private var pending: Set<UUID> = []
    private let sources: @MainActor () -> [Source]
    private let now: @MainActor () -> Date
    private let log: RelayUsageLog?

    public init(sources: @escaping @MainActor () -> [Source], log: RelayUsageLog? = nil, now: @escaping @MainActor () -> Date = { Date() }) {
        self.sources = sources
        self.log = log
        self.now = now
    }

    /// 清掉這支手機存的一台主機的每日統計(主機用量頁的「清除」);其他主機不動。
    public func clearHistory(of hostID: UUID) {
        log?.removeHost(hostID.uuidString)
        guard let index = hostRows.firstIndex(where: { $0.id == hostID }) else { return }
        hostRows[index].history = history(for: hostID)
    }

    /// 免費額度下次重新計算的時刻(UTC 換日),畫面以手機的時區顯示。
    public var quotaResetDate: Date { RelayUsage.nextReset(after: now()) }

    private func history(for hostID: UUID) -> [DayUsage] {
        guard let log else { return [] }
        let byDate = Dictionary(log.days(for: hostID.uuidString).map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        return RelayUsageLog.recentDates(now: now()).map { DayUsage(date: $0, usage: byDate[$0]) }
    }

    /// 有任何中繼服務達到提醒門檻。
    public var hasWarning: Bool { services.contains { $0.level != .normal } }

    /// 這台主機今日的用量;舊版主機沒有用量欄位或讀不到時是 `nil`。
    public func usage(for hostID: UUID) -> HostUsage? { hostRows.first { $0.id == hostID }?.usage }

    public func statusReportedNoUsage(for hostID: UUID) -> Bool { noUsageHosts.contains(hostID) }

    /// 讀每台主機的 `relay.status`;讀不到的主機只列先前的記錄。已經在讀時等同一次的結果。
    public func load() async {
        if let reading { return await reading.value }
        let task = Task { await read() }
        reading = task
        await task.value
    }

    private func read() async {
        defer { reading = nil }
        let sources = sources()
        pending = Set(sources.map(\.hostID))
        refreshRows()
        for source in sources {
            usages[source.hostID] = await usage(from: source)
            pending.remove(source.hostID)
            refreshRows()
        }
    }

    /// 讀一台主機;連不上或舊版主機沒有用量欄位時是 `nil`。
    private func usage(from source: Source) async -> HostUsage? {
        guard let status = try? await source.reader.relayStatus() else { return nil }
        guard let usage = status.usage else {
            noUsageHosts.insert(source.hostID)
            return nil
        }
        noUsageHosts.remove(source.hostID)
        // 讀取途中主機被移除:不要把它的記錄寫回來。
        guard sources().contains(where: { $0.hostID == source.hostID }) else { return nil }
        log?.record(hostID: source.hostID.uuidString, usage: usage)
        let today = RelayUsage.utcDateString(for: now())
        let todayUsage = usage.date == today ? usage : RelayUsage(date: today, messagesReceived: 0, messagesSent: 0)
        return HostUsage(hostName: source.hostName, today: todayUsage, connectedApps: status.connectedApps)
    }

    /// 依**目前**的主機清單重排(讀取途中移除、改名或進 Demo 模式都立刻反映)。
    private func refreshRows() {
        hostRows = sources().compactMap { source in
            let row = HostRow(
                id: source.hostID, hostName: source.hostName, relayURL: source.relayURL, usage: usages[source.hostID],
                isPending: pending.contains(source.hostID), history: history(for: source.hostID))
            return row.usage != nil || row.history.contains { $0.usage != nil } ? row : nil
        }
    }

    private static func aggregate(_ rows: [HostRow]) -> [ServiceUsage] {
        var services: [ServiceUsage] = []
        for row in rows {
            guard let today = row.today, let relayURL = row.relayURL, RelayServiceURL.isValid(relayURL) else { continue }
            if let index = services.firstIndex(where: { RelayServiceURL.isSameService($0.relayURL, relayURL) }) {
                services[index].hostNames.append(row.hostName)
                services[index].estimatedMessages += today.total
            } else {
                services.append(ServiceUsage(relayURL: relayURL, hostNames: [row.hostName], estimatedMessages: today.total))
            }
        }
        return services
    }
}

/// 一台主機用量的長條圖內容(純值):期間內每天的收到與送出,加上標題數字(每天平均,或選到的那一天)。
public struct RelayUsageChartContent: Equatable, Sendable {
    public enum Period: Int, CaseIterable, Sendable {
        case week = 7
        case month = 30
    }

    /// 收到與送出的則數。
    public struct Counts: Equatable, Sendable {
        public var received: Int
        public var sent: Int
        public var total: Int { received + sent }
    }

    /// 一天;`counts` 為 `nil` 表示那天沒有讀到(不是 0)。
    public struct Day: Equatable, Identifiable, Sendable {
        /// UTC 日(`YYYY-MM-DD`)。
        public var date: String
        public var counts: Counts?
        public var id: String { date }
    }

    /// 舊到新,今天在最後。
    public let days: [Day]
    /// 選到的那天;不在期間內就視為沒有選。
    public let selected: Day?

    /// - Parameter history: 近 30 天,今天在前(`RelayUsageModel.HostRow.history`)。
    public init(history: [RelayUsageModel.DayUsage], period: Period, selectedDate: String? = nil) {
        days = history.prefix(period.rawValue).reversed().map { day in
            Day(date: day.date, counts: day.usage.map { Counts(received: $0.messagesReceived, sent: $0.messagesSent) })
        }
        selected = days.first { $0.date == selectedDate }
    }

    /// 每天平均,只算有讀到的日子;一天都沒有是 `nil`。總數是兩個方向各自四捨五入後相加,和圖例的數字對得起來。
    public var dailyAverage: Counts? {
        let read = days.compactMap(\.counts)
        guard !read.isEmpty else { return nil }
        func average(_ value: (Counts) -> Int) -> Int { Int((Double(read.reduce(0) { $0 + value($1) }) / Double(read.count)).rounded()) }
        return Counts(received: average(\.received), sent: average(\.sent))
    }

    /// 標題與圖例的數字:選到某天就是那天的(可能沒有資料),否則每天平均。
    public var headline: Counts? { selected.map(\.counts) ?? dailyAverage }

    /// 點一天:再點同一天取消。
    public func selection(tapping date: String?) -> String? { date == selected?.date ? nil : date }

    /// `YYYY-MM-DD`(西曆)換成這個時區同一天的開始,圖表與標籤才不會差一天;不看手機設定的曆法(民國曆、佛曆的年份不同)。
    public static func displayDate(_ date: String, timeZone: TimeZone = .current) -> Date? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
