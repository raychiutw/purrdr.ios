import Foundation
import Synchronization

/// 一台主機某個 UTC 日的中繼用量(只存這支裝置)。
public struct RelayUsageDay: Codable, Equatable, Sendable {
    public var hostID: String
    public var date: String
    public var messagesReceived: Int
    public var messagesSent: Int

    public init(hostID: String, date: String, messagesReceived: Int, messagesSent: Int) {
        self.hostID = hostID
        self.date = date
        self.messagesReceived = messagesReceived
        self.messagesSent = messagesSent
    }

    public var estimatedInboundMessages: Int { messagesReceived + messagesSent }
}

public protocol RelayUsageStore: Sendable {
    func load() -> [RelayUsageDay]
    func save(_ days: [RelayUsageDay])
}

public final class InMemoryRelayUsageStore: RelayUsageStore {
    private let state = Mutex<[RelayUsageDay]>([])

    public init(days: [RelayUsageDay] = []) { state.withLock { $0 = days } }

    public func load() -> [RelayUsageDay] { state.withLock { $0 } }
    public func save(_ days: [RelayUsageDay]) { state.withLock { $0 = days } }
}

public struct FileRelayUsageStore: RelayUsageStore {
    private let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> [RelayUsageDay] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([RelayUsageDay].self, from: data)) ?? []
    }

    public func save(_ days: [RelayUsageDay]) {
        guard let data = try? JSONEncoder().encode(days) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        #if canImport(Darwin)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = url
        try? excluded.setResourceValues(values)
        #endif
    }
}

/// 中繼用量的每日統計(purrdr.ios#1355):每次讀到主機的 `relay.status` 就記一筆,同日取較大值,保留近 30 天(UTC 日)。
///
/// 只存在這支裝置、不同步、不上傳。檔案寫入在背景序列佇列,不在呼叫端執行緒。
public final class RelayUsageLog: Sendable {
    public static let retentionDays = 30

    private struct State {
        var days: [String: [String: RelayUsageDay]] = [:]
        var loaded = false
    }

    private let state = Mutex(State())
    private let store: any RelayUsageStore
    private let now: @Sendable () -> Date
    private let scheduler: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let saveLock = Mutex<Void>(())

    private static let saveQueue = DispatchQueue(label: "purrdr.relay-usage-save", qos: .utility)

    public init(
        store: any RelayUsageStore, now: @escaping @Sendable () -> Date = { Date() },
        scheduler: (@Sendable (@escaping @Sendable () -> Void) -> Void)? = nil
    ) {
        self.store = store
        self.now = now
        self.scheduler = scheduler ?? { work in Self.saveQueue.async(execute: work) }
    }

    public func record(hostID: String, usage: RelayUsage) {
        let cutoff = Self.cutoffDate(now: now())
        let snapshot: [RelayUsageDay] = state.withLock { state in
            load(&state)
            var perHost = state.days[hostID] ?? [:]
            var day = perHost[usage.date] ?? RelayUsageDay(hostID: hostID, date: usage.date, messagesReceived: 0, messagesSent: 0)
            day.messagesReceived = max(day.messagesReceived, usage.messagesReceived)
            day.messagesSent = max(day.messagesSent, usage.messagesSent)
            perHost[usage.date] = day
            state.days[hostID] = perHost
            prune(&state, cutoff: cutoff)
            return flatten(state)
        }
        persist(snapshot)
    }

    /// 這台主機近 30 天有記錄的日子,新到舊。
    public func days(for hostID: String) -> [RelayUsageDay] {
        let cutoff = Self.cutoffDate(now: now())
        return state.withLock { state in
            load(&state)
            prune(&state, cutoff: cutoff)
            return (state.days[hostID] ?? [:]).values.sorted { $0.date > $1.date }
        }
    }

    public func removeHost(_ hostID: String) {
        let snapshot: [RelayUsageDay] = state.withLock { state in
            load(&state)
            state.days[hostID] = nil
            return flatten(state)
        }
        persist(snapshot)
    }

    public func removeAll() {
        state.withLock {
            $0.days = [:]
            $0.loaded = true
        }
        persist([])
    }

    private func load(_ state: inout State) {
        guard !state.loaded else { return }
        state.loaded = true
        for day in store.load() { state.days[day.hostID, default: [:]][day.date] = day }
    }

    private func prune(_ state: inout State, cutoff: String) {
        for (host, perHost) in state.days {
            let kept = perHost.filter { $0.key >= cutoff }
            state.days[host] = kept.isEmpty ? nil : kept
        }
    }

    private func flatten(_ state: State) -> [RelayUsageDay] {
        state.days.values.flatMap { $0.values }.sorted { ($0.hostID, $0.date) < ($1.hostID, $1.date) }
    }

    private func persist(_ days: [RelayUsageDay]) {
        let store = store
        let saveLock = saveLock
        scheduler { saveLock.withLock { store.save(days) } }
    }

    static func cutoffDate(now: Date) -> String {
        RelayUsage.utcDateString(for: now.addingTimeInterval(-Double(retentionDays - 1) * 86_400))
    }

    /// 近 `count` 天的日期字串(今天在前),給畫面補上「沒有資料」的日子。
    public static func recentDates(now: Date, count: Int = retentionDays) -> [String] {
        (0..<count).map { RelayUsage.utcDateString(for: now.addingTimeInterval(-Double($0) * 86_400)) }
    }
}
