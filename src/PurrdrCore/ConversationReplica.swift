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

    public init(hostId: String, journalId: String, lastSeq: Int = 0, entries: [Entry] = [], layout: Layout? = nil) {
        self.hostId = hostId
        self.journalId = journalId
        self.lastSeq = lastSeq
        self.entries = entries
        self.layout = layout
    }

    public var position: HostServiceProtocol.JournalPosition? { nil }

    public static func merge(_ current: ConversationReplica?, with result: HostServiceProtocol.JournalReadResult, connectedHostId: String) -> MergeOutcome {
        .refetch
    }

    public mutating func recordHeight(_ height: Double, for id: String, width: Double, category: String) {}

    public func knownHeight(for id: String, width: Double, category: String) -> Double? { nil }
}
