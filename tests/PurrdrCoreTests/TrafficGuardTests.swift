import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Testing

#if os(macOS)

/// 流量回歸守門(#168,spec #154):以模擬時間跑一小時，主機有 8 個 Agent,Agent 列表與聊天同時可見(iPad 三欄),
/// 聊天的 Agent 閒置與工作中各半;SSH 另開主題與註記(Claude 方案用量只在它的畫面讀，#177,不在這個情境)。斷言每台主機送出的請求種類、次數與估算位元組在上限內。
///
/// 上限是本機實測值(macOS)約 1.3 倍再取整，推算寫在各斷言旁;回歸(例如聊天畫面改回每輪讀快照)會讓請求數與位元組超出上限。
@MainActor
@Suite("流量回歸守門(一小時情境)", .serialized)
struct TrafficGuardTests {
    static let hour: Duration = .seconds(3600)
    static let chatPane = "w1:p6"
    static let otherPane = "w1:pA"
    /// 8 個 Agent(spec #154 的情境):錄製快照的 3 個，加上以 w1:pB 為樣本的 5 個;w1:pC 一直工作中，其他閒置。
    static let extraAgents = [
        "w1:pC": "00000000-0000-0000-0000-000000000004", "w1:pD": "00000000-0000-0000-0000-000000000005",
        "w1:pE": "00000000-0000-0000-0000-000000000006", "w1:pF": "00000000-0000-0000-0000-000000000007",
        "w1:pG": "00000000-0000-0000-0000-000000000008",
    ]

    /// 情境：聊天的 Agent(w1:p6)每 5 分鐘在閒置與工作中之間切換(閒置起頭，各 30 分鐘);另一個 Agent(w1:pA)
    /// 錯開 2.5 分鐘也每 5 分鐘切換。共 23 個狀態事件，約每分鐘 0.4 個(#159 實測 0.43)。
    /// 聊天的 Agent 工作中每 10 秒寫一行對話紀錄。
    enum Action {
        case status(pane: String, String)
        case appendLine
    }

    static func timeline() -> [(at: Duration, action: Action)] {
        var actions: [(at: Duration, action: Action)] = []
        for block in 1..<12 {
            actions.append((.seconds(block * 300), .status(pane: chatPane, block.isMultiple(of: 2) ? "idle" : "working")))
        }
        for block in 0..<12 {
            actions.append((.seconds(150 + block * 300), .status(pane: otherPane, block.isMultiple(of: 2) ? "idle" : "working")))
        }
        for block in stride(from: 1, to: 12, by: 2) {
            for second in stride(from: 5, to: 300, by: 10) {
                actions.append((.seconds(block * 300 + second), .appendLine))
            }
        }
        return actions.sorted { $0.at < $1.at }
    }

    // MARK: - HTTPS

    /// 每則 WebSocket 訊息的 frame 與 TLS record 開銷(估算;不含 TCP/IP 與 WireGuard,與 SSH 的口徑相同)。
    static let httpsMessageOverhead = 40
    /// WSS 心跳(用真實時間，不在模擬裡，照間隔推算):聊天畫面整小時可見，app 照快速偵測的間隔 ping、主機服務每 15 秒 ping,
    /// 對方各回 pong(研究報告 H3),每個控制 frame 約 35 B。
    static let httpsHeartbeats = Int(hour / HostServiceHeartbeat.quick.interval) + Int(hour / .seconds(15))
    static let httpsHeartbeatBytesPerHour = httpsHeartbeats * 2 * 35

    static let httpsTranscriptPath = "/Users/demo/.claude/projects/-Users-demo-Projects-garden-journal/00000000-0000-0000-0000-000000000001.jsonl"

    /// 主機服務的對話紀錄回應：定位、視窗、追蹤都用協定範例的形狀(檔案 48,213 bytes)。
    static let httpsTranscriptReplies = [
        "transcript.locate": #"{"type":"transcript.locate.result","path":"\#(httpsTranscriptPath)","size":48213}"#,
        "transcript.window": #"{"type":"transcript.window.result","start":47950,"end":48213,"records":[{"length":118,"text":"{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"整理植物照片的標籤\"},\"uuid\":\"u1\"}"},{"length":143,"text":"{\"type\":\"assistant\",\"message\":{\"role\":\"assistant\",\"content\":[{\"type\":\"image\",\"source\":{\"data\":\"\"}}]},\"uuid\":\"a1\"}"}]}"#,
        "transcript.follow": #"{"type":"transcript.follow.result","size":48213,"start":48213,"records":[]}"#,
        "transcript.unfollow": #"{"type":"transcript.unfollow.result"}"#,
        "conversation.open": httpsConversationOpenReply,
        "conversation.close": #"{"type":"conversation.close.result"}"#,
        "conversation.previews": httpsPreviewsReply,
    ]

    /// 聊天開啟的快照:兩則主機已解析的訊息(使用者一句、Agent 一句)。
    static let httpsConversationOpenReply =
        #"{"type":"conversation.open.result","page":{"reset":true,"cursor":"c0","messages":["{\"id\":\"u1\",\"role\":\"user\",\"isSidechain\":false,\"parts\":[{\"type\":\"text\",\"text\":\"整理植物照片的標籤\"}]}","{\"id\":\"a1\",\"role\":\"assistant\",\"isSidechain\":false,\"parts\":[{\"type\":\"text\",\"text\":\"標籤整理好了\"}]}"]}}"#

    /// 列表預覽的回應:每個 Agent 一份主機算好的預覽(沒有這份，主機回 error,列表每次快照都重讀預覽)。
    static let httpsPreviewsReply: String = {
        let panes = ["w1:p6", "w2:p1", "w1:pC", "w1:pD", "w1:pE", "w1:pF", "w1:pG", "w1:pH"]
        let previews = panes.map {
            #"{"key":"\#($0)","change":"whole","version":"v1","text":"標籤整理好了","date":"2026-12-03T01:02:03.000Z","is_from_user":false}"#
        }
        return #"{"type":"conversation.previews.result","previews":[\#(previews.joined(separator: ","))]}"#
    }()

    @Test("HTTPS:一小時(閒置、工作各半，列表與聊天同時可見)的請求數與估算位元組在上限內")
    func httpsHourStaysWithinBudget() async throws {
        // 範例的 2 個 + 另外 6 個(FakeHostService 以範例的第一個 Agent 為樣本加上),共 8 個;w1:pC 一直工作中。
        var statuses = ["w1:p6": "idle", "w2:p1": "working", "w1:pC": "working"]
            .merging(["w1:pD", "w1:pE", "w1:pF", "w1:pG", "w1:pH"].map { ($0, "idle") }) { first, _ in first }
        let service = try await FakeHostService.start(.init(
            agentsReply: .statuses(statuses), transcriptReplies: Self.httpsTranscriptReplies, features: ["conversation_channel"],
            paneScreens: [Self.chatPane: "❯ \n"]))
        defer { Task { await service.stop() } }
        let clock = SimulatedClock()
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: clock.sleep, resyncSleep: clock.sleep)
        let list = AgentListModel(updates: updates, transcripts: TranscriptReader(connection: connection))
        let chat = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: Self.chatPane,
            knownSessionID: nil, cache: InMemoryConversationCache(), clock: ConversationClock(now: clock.now), updates: updates,
            sleep: clock.sleep)
        let listTask = Task { await list.liveUpdates.attach() }
        let chatTask = Task { await chat.run(sleep: clock.sleep) }
        defer {
            listTask.cancel()
            chatTask.cancel()
        }
        let settle = {
            try await Self.settle { (0, [await clock.sleepCount, service.log.messages.count, service.log.sent.count]) }
        }
        try await waitUntil { !service.messages(ofType: "conversation.open").isEmpty }
        try await settle()
        let streamID = try #require(service.messages(ofType: "conversation.open").last?["stream_id"] as? String)

        var appended = 0
        var lines = Fixtures.transcriptLines().makeIterator()
        for (at, action) in Self.timeline() {
            try await Self.run(until: at, clock: clock) { try await settle() }
            switch action {
            case .status(let pane, let status):
                let pane = pane == Self.otherPane ? "w2:p1" : pane
                let lists = service.messages(ofType: "agents.list").count
                statuses[pane] = status
                let current = statuses
                service.update { $0.agentsReply = .statuses(current) }
                service.pushEvent("pane.agent_status_changed", paneID: pane)
                try await waitUntil { service.messages(ofType: "agents.list").count > lists }
            case .appendLine:
                if lines.next() == nil { lines = Fixtures.transcriptLines().makeIterator() }
                let line = lines.next() ?? "{}"
                appended += 1
                let message: [String: Any] = [
                    "id": "g\(appended)", "role": "assistant", "isSidechain": false, "parts": [["type": "text", "text": line]],
                ]
                let messageText = String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
                let update: [String: Any] = [
                    "type": "conversation.update", "stream_id": streamID,
                    "page": ["reset": false, "cursor": "c\(appended)", "messages": [messageText]],
                ]
                try await service.push(String(decoding: try JSONSerialization.data(withJSONObject: update), as: UTF8.self))
            }
        }
        try await Self.run(until: Self.hour, clock: clock) { try await settle() }
        listTask.cancel()
        chatTask.cancel()

        let received = service.log.messages
        let sent = service.log.sent
        let messages = received.map { (Self.messageType($0) ?? "?", $0) } + sent.map { ("← " + (Self.messageType($0) ?? "?"), $0) }
        let counts = Dictionary(grouping: messages, by: \.0).mapValues(\.count)
        var bytesByKind = Dictionary(grouping: messages, by: \.0).mapValues { group in
            group.reduce(0) { $0 + $1.1.utf8.count + Self.httpsMessageOverhead }
        }
        bytesByKind["心跳"] = Self.httpsHeartbeatBytesPerHour
        let bytes = bytesByKind.values.reduce(0, +)
        Self.report("HTTPS", counts: counts.merging(["心跳": Self.httpsHeartbeats]) { $1 }, bytes: bytesByKind)
        let breakdown = Self.breakdown(counts: counts, bytes: bytesByKind)

        #expect(counts["agents.list", default: 0] <= 190, "快照：連上與訂閱對帳 2 + 每個狀態事件 1(23) + 訂閱期間每 30 秒重讀 1(約 120,#810);實測 146")
        #expect(counts["events.subscribe", default: 0] <= 2)
        #expect(counts["conversation.open", default: 0] <= 2, "對話由主機服務推送，只開一次")
        #expect(counts["transcript.follow", default: 0] == 0, "聊天改走 conversation.open，不再開 transcript.follow")
        #expect(counts["transcript.previews", default: 0] == 0, "預覽改走 conversation.previews")
        #expect(counts["conversation.previews", default: 0] <= 60, "預覽：第一次全部 1 + 狀態變了的 Agent + 有工作中的 Agent 時每 30 秒一次，實測待 CI 確認\n\(breakdown)")
        #expect(counts["pane.read", default: 0] <= 420, "聊天輪詢讀畫面：實測 324(工作中約每 6 秒一次，#204);pane 不見時同一輪只讀一次\n\(breakdown)")
        #expect(received.count <= 650, "app 送出的訊息：實測 494(讀畫面 324、快照 146、預覽 12、定位 8、連線與訂閱等 4)\n\(breakdown)")
        #expect(bytes <= Self.httpsHourBudget, "位元組 \(bytes)\n\(breakdown)")
    }

    /// HTTPS 一小時的位元組上限：列表訂閱期間每 30 秒重讀(#810)後 CI 實測 998,445 B 的 1.3 倍(`agents.list` 回應約 0.6 MB、推送的對話紀錄約 0.21 MB、讀畫面、心跳)。
    /// 聊天改回每輪讀快照會多約 1,350 × 0.65 KB ≈ 0.9 MB。
    static let httpsHourBudget = 1_300_000

    static func messageType(_ text: String) -> String? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])?["type"] as? String
    }

    // MARK: - 模擬時間

    /// 把模擬時間一步步推到 `target`:每次推到下一個到期的等待，等被測物做完再推下一步。
    static func run(until target: Duration, clock: SimulatedClock, settle: () async throws -> Void) async throws {
        while await clock.elapsed < target {
            let next = min(await clock.nextDeadline ?? target, target)
            await clock.advance(to: next)
            try await settle()
            if next >= target { break }
        }
    }

    /// 經真正的網路(本機 WebSocket 伺服器)時等到被測物停下來：沒有進行中的主機請求，且連續幾次檢查都沒有新的等待或請求。
    /// 回應走真的 socket,所以每次檢查之間要真的讓出一小段時間;以檢查次數為界，不設實際時間的上限。
    static func settle(_ probe: () async -> (inFlight: Int, signature: [Int])) async throws {
        var last: [Int] = []
        var quiet = 0
        var checks = 0
        while quiet < 3 {
            checks += 1
            guard checks < 100_000 else {
                Issue.record("模擬時間推進後，被測物一直沒有停下來")
                throw CancellationError()
            }
            // 固定等待:判斷「停下來了」要在真 socket 的回應之間讓出時間,沒有單一的完成訊號。
            try await Task.sleep(for: .microseconds(150))
            let (inFlight, signature) = await probe()
            quiet = inFlight == 0 && signature == last ? quiet + 1 : 0
            last = signature
        }
    }

    /// 印出各種類的次數與估算位元組(CI 紀錄裡看得到，更新研究報告用)。
    /// 各訊息種類的次數與位元組(依位元組由大到小),斷言失敗時附在訊息裡。
    static func breakdown(counts: [String: Int], bytes: [String: Int]) -> String {
        bytes.sorted { $0.value > $1.value }.map { "\($0.key): \(counts[$0.key] ?? 0) 次 \($0.value) B" }.joined(separator: "\n")
    }

    static func report(_ name: String, counts: [String: Int], bytes: [String: Int]) {
        let lines = Set(counts.keys).union(bytes.keys).sorted().map { kind in
            "  \(kind): \(counts[kind].map(String.init) ?? "-") 次，\(bytes[kind].map(String.init) ?? "-") B"
        }
        print("流量守門 \(name) 一小時:\n" + lines.joined(separator: "\n") + "\n  估算位元組合計: \(bytes.values.reduce(0, +))")
    }
}

#endif
