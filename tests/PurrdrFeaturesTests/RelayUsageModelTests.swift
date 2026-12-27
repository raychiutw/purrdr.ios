import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 中繼用量 model(purrdr.ios#1332、purrdr.host#329):單台顯示、依中繼服務加總、接近免費額度時提醒。
@MainActor
@Suite("中繼用量:model")
struct RelayUsageModelTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_797_100_000)  // 2026-12-12T18:26:40Z
    static let today = RelayUsage.utcDateString(for: now)
    static let relayA = "wss://purrdr-relay.alpha.workers.dev"
    static let relayB = "wss://purrdr-relay.beta.workers.dev"

    struct FakeReader: HostRelayStatusReading {
        var result: Result<HostRelayStatus, any Error>
        func relayStatus() async throws -> HostRelayStatus { try result.get() }
    }

    struct Unreachable: Error {}

    static func status(received: Int, sent: Int, apps: Int = 1, date: String = today) -> HostRelayStatus {
        HostRelayStatus(connectedApps: apps, usage: RelayUsage(date: date, messagesReceived: received, messagesSent: sent))
    }

    static func source(_ name: String, relay: String?, status: HostRelayStatus?) -> RelayUsageModel.Source {
        RelayUsageModel.Source(
            hostID: UUID(), hostName: name, relayURL: relay,
            reader: FakeReader(result: status.map { .success($0) } ?? .success(HostRelayStatus())))
    }

    func makeModel(_ sources: [RelayUsageModel.Source]) -> RelayUsageModel {
        RelayUsageModel(sources: { sources }, now: { Self.now })
    }

    @Test("單台:顯示今日收送訊息數與連線中的 app 數")
    func singleHostShowsTodayCounts() async {
        let host = Self.source("Mac mini", relay: Self.relayA, status: Self.status(received: 120, sent: 340, apps: 2))
        let model = makeModel([host])

        await model.load()

        let usage = model.usage(for: host.hostID)
        #expect(usage?.messagesReceived == 120)
        #expect(usage?.messagesSent == 340)
        #expect(usage?.connectedApps == 2)
    }

    @Test("舊主機沒有用量欄位:不顯示、不計入加總")
    func hostWithoutUsageFieldsIsHidden() async {
        let old = Self.source("舊主機", relay: Self.relayA, status: HostRelayStatus(connectedApps: 1))
        let model = makeModel([old])

        await model.load()

        #expect(model.usage(for: old.hostID) == nil)
        #expect(model.services.isEmpty)
    }

    @Test("讀不到狀態的主機:略過,其他主機照常")
    func unreadableHostIsSkipped() async {
        let broken = RelayUsageModel.Source(hostID: UUID(), hostName: "斷線", relayURL: Self.relayA, reader: FakeReader(result: .failure(Unreachable())))
        let fine = Self.source("正常", relay: Self.relayA, status: Self.status(received: 10, sent: 20))
        let model = makeModel([broken, fine])

        await model.load()

        #expect(model.usage(for: broken.hostID) == nil)
        #expect(model.services.first?.estimatedMessages == 30)
        #expect(model.services.first?.hostNames == ["正常"])
    }

    @Test("多台:同一個中繼服務的主機加總(兩個方向相加),不同服務分開;網址 https 與 wss 寫法視為同一個")
    func hostsOnSameServiceAreSummed() async {
        let first = Self.source("A1", relay: Self.relayA, status: Self.status(received: 100, sent: 200))
        let second = Self.source("A2", relay: "https://PURRDR-relay.alpha.workers.dev", status: Self.status(received: 10, sent: 20))
        let other = Self.source("B1", relay: Self.relayB, status: Self.status(received: 1, sent: 2))
        let model = makeModel([first, second, other])

        await model.load()

        #expect(model.services.count == 2)
        let alpha = model.services.first { RelayServiceURL.isSameService($0.relayURL, Self.relayA) }
        #expect(alpha?.estimatedMessages == 330)
        #expect(alpha?.hostNames == ["A1", "A2"])
        let beta = model.services.first { RelayServiceURL.isSameService($0.relayURL, Self.relayB) }
        #expect(beta?.estimatedMessages == 3)
    }

    @Test("沒有記錄中繼服務網址的主機:單台顯示,但不歸到任何服務")
    func hostWithoutRelayURLIsNotAggregated() async {
        let host = Self.source("舊配對", relay: nil, status: Self.status(received: 5, sent: 5))
        let model = makeModel([host])

        await model.load()

        #expect(model.usage(for: host.hostID)?.messagesSent == 5)
        #expect(model.services.isEmpty)
    }

    @Test("門檻:低於 80% 不提醒,達到 80% 警告,達到 100% 超過")
    func thresholdLevels() async {
        let limit = RelayFreeTier.dailyInboundMessages
        let cases: [(Int, RelayUsageModel.Level)] = [
            (limit * 79 / 100, .normal), (limit * 80 / 100, .warning), (limit - 1, .warning), (limit, .exceeded), (limit * 2, .exceeded),
        ]
        for (messages, expected) in cases {
            let host = Self.source("H", relay: Self.relayA, status: Self.status(received: 0, sent: messages))
            let model = makeModel([host])
            await model.load()
            #expect(model.services.first?.level == expected, "訊息數 \(messages)")
        }
    }

    @Test("有任一個服務達警告:model 回報需要提醒")
    func warningSurfacesOnModel() async {
        let heavy = Self.source("H", relay: Self.relayA, status: Self.status(received: 0, sent: RelayFreeTier.dailyInboundMessages * 9 / 10))
        let light = Self.source("L", relay: Self.relayB, status: Self.status(received: 1, sent: 1))
        let model = makeModel([heavy, light])

        await model.load()

        #expect(model.hasWarning)
        #expect(model.services.first { RelayServiceURL.isSameService($0.relayURL, Self.relayB) }?.level == .normal)
    }

    @Test("沒有任何服務達門檻:不需要提醒")
    func noWarningWhenFarBelowLimit() async {
        let model = makeModel([Self.source("H", relay: Self.relayA, status: Self.status(received: 1, sent: 1))])

        await model.load()

        #expect(model.hasWarning == false)
    }

    @Test("主機回報的日期不是今天(UTC):今天的數字視為 0,不把昨天的用量加進來")
    func staleDateCountsAsZero() async {
        let stale = Self.source("H", relay: Self.relayA, status: Self.status(received: 900_000, sent: 900_000, date: "2026-12-11"))
        let model = makeModel([stale])

        await model.load()

        #expect(model.usage(for: stale.hostID)?.messagesReceived == 0)
        #expect(model.usage(for: stale.hostID)?.messagesSent == 0)
        #expect(model.services.first?.level == .normal)
    }

    @Test("重新讀取:用量更新,不重複加總")
    func reloadReplacesPreviousResult() async {
        let sources = Mutable([Self.source("H", relay: Self.relayA, status: Self.status(received: 1, sent: 1))])
        let model = RelayUsageModel(sources: { sources.value }, now: { Self.now })
        await model.load()

        sources.value = [Self.source("H", relay: Self.relayA, status: Self.status(received: 5, sent: 5))]
        await model.load()

        #expect(model.services.first?.estimatedMessages == 10)
    }

    func makeLoggedModel(_ sources: [RelayUsageModel.Source], log: RelayUsageLog) -> RelayUsageModel {
        RelayUsageModel(sources: { sources }, log: log, now: { Self.now })
    }

    static func makeLog() -> RelayUsageLog {
        RelayUsageLog(store: InMemoryRelayUsageStore(), now: { now }, scheduler: { $0() })
    }

    @Test("每日序列:今天有讀到,其他日子是沒有資料而不是 0")
    func historyDistinguishesNoDataFromZero() async throws {
        let log = Self.makeLog()
        let host = Self.source("H", relay: Self.relayA, status: Self.status(received: 0, sent: 0))
        log.record(hostID: host.hostID.uuidString, usage: RelayUsage(date: "2026-12-10", messagesReceived: 4, messagesSent: 6))
        let model = makeLoggedModel([host], log: log)

        await model.load()

        let history = model.hostRows.first?.history ?? []
        #expect(history.count == RelayUsageLog.retentionDays)
        #expect(history.first?.date == Self.today)
        #expect(history.first?.usage?.estimatedInboundMessages == 0)
        #expect(try history.element(at: 1).usage == nil)
        #expect(try history.element(at: 2).usage?.estimatedInboundMessages == 10)
    }

    @Test("讀不到的主機不補零;先前記到的歷史不受影響")
    func unreadableHostRecordsNothing() async {
        let log = Self.makeLog()
        let broken = RelayUsageModel.Source(hostID: UUID(), hostName: "斷線", relayURL: Self.relayA, reader: FakeReader(result: .failure(Unreachable())))
        let model = makeLoggedModel([broken], log: log)

        await model.load()

        #expect(log.days(for: broken.hostID.uuidString).isEmpty)
    }

    @Test("同一天讀兩次、第二次較小(主機重啟):歷史保留較大值")
    func restartKeepsLargerValue() async {
        let log = Self.makeLog()
        let id = UUID()
        let big = RelayUsageModel.Source(hostID: id, hostName: "H", relayURL: Self.relayA, reader: FakeReader(result: .success(Self.status(received: 100, sent: 100))))
        let small = RelayUsageModel.Source(hostID: id, hostName: "H", relayURL: Self.relayA, reader: FakeReader(result: .success(Self.status(received: 1, sent: 1))))
        await makeLoggedModel([big], log: log).load()
        let model = makeLoggedModel([small], log: log)

        await model.load()

        #expect(model.hostRows.first?.history.first?.usage?.estimatedInboundMessages == 200)
    }

    @Test("清除一台主機的記錄:只有那一台變成沒有資料,今天的數字與其他主機不變")
    func clearHistoryOfOneHost() async throws {
        let log = Self.makeLog()
        let cleared = Self.source("A", relay: Self.relayA, status: Self.status(received: 1, sent: 1))
        let kept = Self.source("B", relay: Self.relayA, status: Self.status(received: 2, sent: 2))
        let model = makeLoggedModel([cleared, kept], log: log)
        await model.load()

        model.clearHistory(of: cleared.hostID)

        #expect(model.hostRows.map(\.id) == [cleared.hostID, kept.hostID])
        #expect(try model.hostRows.element(at: 0).history.allSatisfy { $0.usage == nil })
        #expect(try model.hostRows.element(at: 0).usage?.messagesReceived == 1)
        #expect(try model.hostRows.element(at: 1).history.first?.usage?.estimatedInboundMessages == 4)
        #expect(log.days(for: cleared.hostID.uuidString).isEmpty)
        #expect(log.days(for: kept.hostID.uuidString).count == 1)
    }

    @Test("離線但有記錄的主機照樣列出,今天稍早記下的算進額度;記錄清掉後就不再有資料")
    func offlineHostKeepsItsHistory() async {
        let log = Self.makeLog()
        let offline = RelayUsageModel.Source(
            hostID: UUID(), hostName: "離線", relayURL: Self.relayA, reader: FakeReader(result: .failure(Unreachable())))
        log.record(hostID: offline.hostID.uuidString, usage: RelayUsage(date: Self.today, messagesReceived: 3, messagesSent: 4))
        let model = makeLoggedModel([offline], log: log)

        await model.load()

        #expect(model.hostRows.map(\.hostName) == ["離線"])
        #expect(model.hostRows.first?.usage == nil)
        #expect(model.services.first?.estimatedMessages == 7)

        model.clearHistory(of: offline.hostID)
        #expect(model.hostRows.first?.today == nil)
        #expect(log.days(for: offline.hostID.uuidString).isEmpty)
    }

    /// 測試決定什麼時候回應的主機;等待途中被取消就丟錯,和真的連線一樣。
    actor GatedReader: HostRelayStatusReading {
        private(set) var reads = 0
        /// 放行後的讀取立刻回應:多讀一次時測試會失敗,不會卡住。
        private var isReleased = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var arrivals: [CheckedContinuation<Void, Never>] = []

        func relayStatus() async throws -> HostRelayStatus {
            reads += 1
            arrivals.forEach { $0.resume() }
            arrivals = []
            if !isReleased { await withCheckedContinuation { waiting.append($0) } }
            try Task.checkCancellation()
            return await RelayUsageModelTests.status(received: 5, sent: 5)
        }

        func waitForRead() async {
            if waiting.isEmpty { await withCheckedContinuation { arrivals.append($0) } }
        }

        func release() {
            isReleased = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    @Test("讀取途中離開頁面(呼叫端被取消):讀取照樣完成,不會把主機清空")
    func leavingPageDoesNotDropResult() async {
        let reader = GatedReader()
        let source = RelayUsageModel.Source(hostID: UUID(), hostName: "H", relayURL: Self.relayA, reader: reader)
        let model = makeModel([source])
        let page = Task { await model.load() }
        await reader.waitForRead()

        page.cancel()
        await reader.release()
        await page.value

        #expect(model.usage(for: source.hostID)?.messagesReceived == 5)
        #expect(!model.isLoading)
        #expect(await reader.reads == 1)
    }

    @Test("還在等回覆的主機是讀取中,不是離線")
    func waitingHostIsPendingNotOffline() async {
        let log = Self.makeLog()
        let reader = GatedReader()
        let source = RelayUsageModel.Source(hostID: UUID(), hostName: "H", relayURL: Self.relayA, reader: reader)
        log.record(hostID: source.hostID.uuidString, usage: RelayUsage(date: "2026-12-10", messagesReceived: 1, messagesSent: 1))
        let model = makeLoggedModel([source], log: log)
        let page = Task { await model.load() }
        await reader.waitForRead()

        #expect(model.hostRows.first?.isPending == true)

        await reader.release()
        await page.value
        #expect(model.hostRows.first?.isPending == false)
        #expect(model.hostRows.first?.usage != nil)
    }

    @Test("讀取途中再讀(進主機用量頁、下拉):等同一次,不重複問主機")
    func overlappingLoadsShareOneRead() async {
        let reader = GatedReader()
        let model = makeModel([RelayUsageModel.Source(hostID: UUID(), hostName: "H", relayURL: Self.relayA, reader: reader)])
        let first = Task { await model.load() }
        await reader.waitForRead()
        #expect(model.isLoading)
        // 第二次在第一次進行中開始;放行由它自己之後的工作觸發,所以一定重疊。
        let releasing = Task { await reader.release() }
        await model.load()
        await first.value
        await releasing.value

        #expect(await reader.reads == 1)
    }

    @Test("讀取途中主機改名、移除:用目前的清單,移除的不會再冒出來也不留記錄")
    func rowsFollowCurrentSources() async {
        let log = Self.makeLog()
        let reader = GatedReader()
        let kept = Self.source("舊名", relay: Self.relayA, status: Self.status(received: 1, sent: 1))
        let removed = RelayUsageModel.Source(hostID: UUID(), hostName: "移除的", relayURL: Self.relayA, reader: reader)
        let sources = Mutable([kept, removed])
        let model = RelayUsageModel(sources: { sources.value }, log: log, now: { Self.now })
        let page = Task { await model.load() }
        await reader.waitForRead()

        var renamed = kept
        renamed.hostName = "新名"
        sources.value = [renamed]
        await reader.release()
        await page.value

        #expect(model.hostRows.map(\.hostName) == ["新名"])
        #expect(model.services.first?.hostNames == ["新名"])
        #expect(log.days(for: removed.hostID.uuidString).isEmpty)
    }

    @Test("免費額度的重設時刻:下一個 UTC 午夜;剛好午夜時是再下一個")
    func quotaResetsAtNextUTCMidnight() {
        // 2026-12-12T18:26:40Z → 2026-12-13T00:00:00Z
        let midnight = Date(timeIntervalSince1970: 1_797_120_000)
        #expect(makeModel([]).quotaResetDate == midnight)
        #expect(RelayUsage.nextReset(after: midnight) == midnight.addingTimeInterval(86_400))
    }

    @Test("用掉的百分比:用過但很少不寫成 0", arguments: [(0, "0"), (1, "<"), (4_200, "0.2"), (1_000_000, "50")])
    func usedPercentText(messages: Int, expected: String) {
        let service = RelayUsageModel.ServiceUsage(relayURL: Self.relayA, hostNames: [], estimatedMessages: messages)
        #expect(service.usedPercentText.hasPrefix(expected), "\(service.usedPercentText)")
        #expect(service.usedPercentText.contains("%"))
    }

    final class Mutable<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }
}
