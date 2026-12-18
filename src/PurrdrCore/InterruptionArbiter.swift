public enum InterruptionPriority: Sendable, Equatable {
    case expiringAnswer
    case decision
    case notice

    fileprivate var rank: Int {
        switch self {
        case .expiringAnswer: 0
        case .decision: 1
        case .notice: 2
        }
    }
}

public struct InterruptionTask: Hashable, Sendable {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct InterruptionArbiter<ID: Hashable & Sendable>: Sendable {
    public struct Entry: Sendable, Equatable {
        public let id: ID
        public let kind: InterruptionPriority
    }

    private struct Item: Sendable {
        var kind: InterruptionPriority
        let order: Int
    }

    private var items: [ID: Item] = [:]
    private var postponed: Set<ID> = []
    private var tasks: Set<InterruptionTask> = []
    private var presentedID: ID?
    private var nextOrder = 0

    public init() {}

    public var presented: Entry? {
        presentedID.flatMap { id in items[id].map { Entry(id: id, kind: $0.kind) } }
    }

    public var waiting: [Entry] {
        items
            .filter { $0.key != presentedID && !postponed.contains($0.key) }
            .sorted { ($0.value.kind.rank, $0.value.order) < ($1.value.kind.rank, $1.value.order) }
            .map { Entry(id: $0.key, kind: $0.value.kind) }
    }

    public var hasTask: Bool { !tasks.isEmpty }

    public mutating func submit(_ id: ID, kind: InterruptionPriority) {
        if items[id] != nil {
            items[id]?.kind = kind
        } else {
            items[id] = Item(kind: kind, order: nextOrder)
            nextOrder += 1
        }
        advance()
    }

    public mutating func withdraw(_ id: ID) {
        items[id] = nil
        if presentedID == id { presentedID = nil }
        advance()
    }

    public mutating func resolve(_ id: ID) {
        withdraw(id)
    }

    public mutating func postpone(_ id: ID) {
        postponed.insert(id)
        if presentedID == id { presentedID = nil }
        advance()
    }

    public mutating func open(_ id: ID) {
        guard items[id] != nil, !postponed.contains(id) else { return }
        presentedID = id
    }

    public mutating func recall(where matches: (ID) -> Bool) {
        postponed = postponed.filter { !matches($0) }
        advance()
    }

    public mutating func beginTask(_ task: InterruptionTask) {
        tasks.insert(task)
    }

    public mutating func endTask(_ task: InterruptionTask) {
        tasks.remove(task)
        advance()
    }

    private mutating func advance() {
        guard presentedID == nil, tasks.isEmpty else { return }
        presentedID = waiting.first?.id
    }
}
