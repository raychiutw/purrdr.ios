import Foundation

/// 手機上的對話副本(ADR-0019、#761):存主機服務事件日誌的事件、最後序號與排版高度。
public struct ConversationReplica: Sendable, Equatable, Codable {
    /// 一則訊息事件;`message` 是主機給的 JSON 原文。
    public struct Entry: Sendable, Equatable, Codable {
        public var id: String
        public var seq: Int
        public var message: String

        public init(id: String, seq: Int, message: String) {
            self.id = id
            self.seq = seq
            self.message = message
        }
    }

    /// 某個列寬與字級下量過的列高。
    public struct Layout: Sendable, Equatable, Codable {
        public var width: Double
        public var category: String
        public var heights: [String: Double]
    }

    public enum MergeOutcome: Sendable, Equatable {
        case updated(ConversationReplica, rebuilt: Bool)
        /// 位置對不上:丟掉副本、不帶位置重讀。
        case refetch
    }

    public private(set) var hostId: String
    public private(set) var journalId: String
    public private(set) var lastSeq: Int
    public private(set) var entries: [Entry]
    public private(set) var layout: Layout?
    /// 最後一次成功與主機同步的時間(離線時標示「最後更新」);舊副本沒有。
    public private(set) var updatedAt: Date?

    public init(hostId: String, journalId: String, lastSeq: Int = 0, entries: [Entry] = [], layout: Layout? = nil, updatedAt: Date? = nil) {
        self.updatedAt = updatedAt
        self.hostId = hostId
        self.journalId = journalId
        self.lastSeq = lastSeq
        self.entries = entries
        self.layout = layout
    }

    /// 續讀用的位置;還沒收過事件時沒有。
    public var position: HostServiceProtocol.JournalPosition? {
        lastSeq > 0 ? HostServiceProtocol.JournalPosition(hostId: hostId, journalId: journalId, seq: lastSeq) : nil
    }

    /// 內容自洽:事件序號嚴格遞增、都不超過最後序號。讀回來不自洽就當壞掉。
    public var isConsistent: Bool {
        var previous = 0
        for entry in entries {
            guard entry.seq > previous, entry.seq <= lastSeq else { return false }
            previous = entry.seq
        }
        return lastSeq >= 0
    }

    /// 把一次讀取的結果併進副本。
    public static func merge(_ current: ConversationReplica?, with result: HostServiceProtocol.JournalReadResult, connectedHostId: String) -> MergeOutcome {
        let resultHostId = result.hostId ?? connectedHostId
        guard resultHostId == connectedHostId else { return .refetch }
        var base: ConversationReplica
        var rebuilt = false
        if result.reset || current == nil {
            base = ConversationReplica(hostId: resultHostId, journalId: result.journalId, layout: current?.layout)
            rebuilt = true
        } else if let current, current.hostId == resultHostId, current.journalId == result.journalId {
            base = current
        } else {
            return .refetch
        }
        guard base.apply(result.events, resultLastSeq: result.lastSeq, isRebuild: rebuilt) else { return .refetch }
        return .updated(base, rebuilt: rebuilt)
    }

    private mutating func apply(_ events: [HostServiceProtocol.JournalEvent], resultLastSeq: Int, isRebuild: Bool) -> Bool {
        guard resultLastSeq >= lastSeq else { return false }
        var expected = lastSeq + 1
        for (index, event) in events.enumerated() {
            if isRebuild && index == 0 {
                guard event.seq >= 1 else { return false }
                expected = event.seq
            }
            guard event.seq == expected else { return false }
            expected += 1
            let id = Self.messageId(in: event.message) ?? "seq-\(event.seq)"
            let entry = Entry(id: id, seq: event.seq, message: event.message)
            if let existing = entries.firstIndex(where: { $0.id == id }) {
                entries[existing] = entry
                layout?.heights[id] = nil
            } else {
                entries.append(entry)
            }
            lastSeq = event.seq
        }
        if events.isEmpty && resultLastSeq > lastSeq && !isRebuild { return false }
        return true
    }

    private static func messageId(in message: String) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any] else { return nil }
        return object["id"] as? String
    }

    /// 記下最後一次成功同步的時間。
    public mutating func markUpdated(at date: Date) {
        updatedAt = date
    }

    /// 記下量到的列高;列寬或字級換了就丟掉舊的,只留這個。
    public mutating func recordHeight(_ height: Double, for id: String, width: Double, category: String) {
        guard height > 0, height.isFinite else { return }
        if var current = layout, current.width == width, current.category == category {
            current.heights[id] = height
            layout = current
        } else {
            layout = Layout(width: width, category: category, heights: [id: height])
        }
    }

    /// 同一列寬與字級下量過的列高。
    public func knownHeight(for id: String, width: Double, category: String) -> Double? {
        guard let layout, layout.width == width, layout.category == category else { return nil }
        return layout.heights[id]
    }
}
