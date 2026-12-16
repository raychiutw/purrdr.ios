import Crypto
import Foundation

/// 一組連線方式的位置:主機 × 連線識別(ADR-0034)。權杖、租約、退役狀態都以它為鍵。
public struct ConnectionSlot: Hashable, Sendable {
    public let host: UUID
    public let connection: ConnectionID

    public init(host: UUID, connection: ConnectionID) {
        self.host = host
        self.connection = connection
    }
}

/// 撥號互斥鍵(#1383):同一把鍵同一時間只能有一條連線。
/// 中繼是 app 金鑰(同一把金鑰的第二條連線,中繼會以 4000 取代前一條);HTTPS 與 SSH 沒有。
/// 鍵只看「實際用的那把 app 金鑰的值」(雜湊):撤銷用的金鑰與主連線不同(例如丟掉別台主機的權杖),就不互踢、不必鎖。
public struct ExclusivityKey: Hashable, Sendable {
    public let host: UUID
    public let kind: String

    public init(host: UUID, kind: String) {
        self.host = host
        self.kind = kind
    }

    public static func appKey(host: UUID) -> ExclusivityKey { ExclusivityKey(host: host, kind: "app_key") }

    /// 這台主機、這把 app 金鑰(以值的 SHA-256 前 8 bytes 區分,不存金鑰本身)。
    public static func appKey(host: UUID, value: String) -> ExclusivityKey {
        let digest = SHA256.hash(data: Data(value.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return ExclusivityKey(host: host, kind: "app_key:" + digest)
    }
}

public enum OrphanReason: Equatable, Sendable {
    /// 主機拒絕或連線錯誤。
    case failed(code: String)
    case deadlineExceeded
    /// adapter 宣告這一組沒有可用的撤銷管道(不再無聲略過)。
    case noRevocationPath
    /// 位址還沒重新確認:不對可能被改過的位址送權杖(#572)。
    case hostUnconfirmed
}

/// 一次退役的最終結果。只有 `.orphaned` 會進「可能有孤兒裝置」。
public enum RetirementOutcome: Equatable, Sendable {
    case revoked
    /// 這把權杖還被同主機另一組使用:只刪本組的鍵,不撤銷。
    case keptShared
    /// 主機自己會作廢,不需要撤銷(例:還在等核准的 HTTPS 配對)。
    case expiresOnHost
    case orphaned(OrphanReason)
}

public enum RetirementReason: String, Sendable {
    case replaced, repaired, connectionRemoved, hostRemoved, unsavedPairing, wrongHost
}

/// 權杖退役的規則(#1383),寫成純值狀態機,形狀同 `ConnectionFailoverEngine`:
/// 輸入事件、輸出決策,**不碰連線也不讀時鐘**(期限到了由呼叫端送 `deadlineReached`);執行器只執行決策。
///
/// 規則:共用權杖不撤銷、位址未確認不送、沒有撤銷管道一律孤兒、同一條線(互斥鍵,沒有就是同一個 slot)的多次退役依序排隊、
/// 期限到就取消不等、晚到的結果丟掉、租約在那條線最後一個退役結算時釋放,並在釋放當下依「那組是否在用」決定重連。
public struct TokenRetirementEngine: Sendable {
    public typealias ID = Int

    public enum Plan: Equatable, Sendable {
        /// 要去撤銷(由執行器跑 adapter 給的工作)。
        case attempt
        case notNeeded(RetirementOutcome)
        case unavailable(OrphanReason)
    }

    public struct Request: Equatable, Sendable {
        public var slot: ConnectionSlot
        public var token: String
        public var exclusivityKey: ExclusivityKey?
        /// 同主機另一組存著同一把權杖(撤銷會把那一組一起登出)。
        public var isShared: Bool
        public var isUnconfirmed: Bool
        public var plan: Plan

        public init(
            slot: ConnectionSlot, token: String, exclusivityKey: ExclusivityKey?, isShared: Bool, isUnconfirmed: Bool, plan: Plan
        ) {
            self.slot = slot
            self.token = token
            self.exclusivityKey = exclusivityKey
            self.isShared = isShared
            self.isUnconfirmed = isUnconfirmed
            self.plan = plan
        }
    }

    public enum Event: Equatable, Sendable {
        case retire(ID, Request)
        case attemptSucceeded(ID, inUse: Bool)
        case attemptFailed(ID, code: String, inUse: Bool)
        case deadlineReached(ID, inUse: Bool)
    }

    public enum Decision: Equatable, Sendable {
        case acquireLease(ExclusivityKey)
        case start(ID, deadline: Duration)
        case cancel(ID)
        case settled(ID, RetirementOutcome)
        case releaseLease(ExclusivityKey)
        case reconnect(ConnectionSlot)
        /// 同槽同權杖已經在退役中:不重複撤銷。
        case duplicate(of: ID)
    }

    private enum Lane: Hashable, Sendable {
        case key(ExclusivityKey)
        case slot(ConnectionSlot)
    }

    private struct Entry: Sendable {
        var request: Request
        var lane: Lane
    }

    public let deadline: Duration
    private var entries: [ID: Entry] = [:]
    /// 每條線依序的退役;第一個是進行中的。
    private var lanes: [Lane: [ID]] = [:]

    public init(deadline: Duration = .seconds(10)) {
        self.deadline = deadline
    }

    public mutating func handle(_ event: Event) -> [Decision] {
        switch event {
        case .retire(let id, let request): return retire(id, request)
        case .attemptSucceeded(let id, let inUse): return finish(id, outcome: .revoked, inUse: inUse, cancels: false)
        case .attemptFailed(let id, let code, let inUse):
            return finish(id, outcome: .orphaned(.failed(code: code)), inUse: inUse, cancels: false)
        case .deadlineReached(let id, let inUse):
            return finish(id, outcome: .orphaned(.deadlineExceeded), inUse: inUse, cancels: true)
        }
    }

    private mutating func retire(_ id: ID, _ request: Request) -> [Decision] {
        if let existing = entries.first(where: { $0.value.request.slot == request.slot && $0.value.request.token == request.token }) {
            return [.duplicate(of: existing.key)]
        }
        if request.isShared { return [.settled(id, .keptShared)] }
        if request.isUnconfirmed { return [.settled(id, .orphaned(.hostUnconfirmed))] }
        switch request.plan {
        case .notNeeded(let outcome): return [.settled(id, outcome)]
        case .unavailable(let reason): return [.settled(id, .orphaned(reason))]
        case .attempt: break
        }
        let lane = request.exclusivityKey.map(Lane.key) ?? .slot(request.slot)
        entries[id] = Entry(request: request, lane: lane)
        var queue = lanes[lane] ?? []
        queue.append(id)
        lanes[lane] = queue
        guard queue.count == 1 else { return [] }
        var decisions: [Decision] = []
        if let key = request.exclusivityKey { decisions.append(.acquireLease(key)) }
        decisions.append(.start(id, deadline: deadline))
        return decisions
    }

    /// 進行中(隊首)的退役才會被結果或期限結算;排隊中、已結算與不認得的 id 一律丟掉。
    private mutating func finish(_ id: ID, outcome: RetirementOutcome, inUse: Bool, cancels: Bool) -> [Decision] {
        guard let entry = entries[id], lanes[entry.lane]?.first == id else { return [] }
        entries[id] = nil
        var queue = lanes[entry.lane] ?? []
        queue.removeFirst()
        var decisions: [Decision] = cancels ? [.cancel(id)] : []
        decisions.append(.settled(id, outcome))
        if let next = queue.first {
            lanes[entry.lane] = queue
            decisions.append(.start(next, deadline: deadline))
        } else {
            lanes[entry.lane] = nil
            if let key = entry.request.exclusivityKey {
                decisions.append(.releaseLease(key))
                if inUse { decisions.append(.reconnect(entry.request.slot)) }
            }
        }
        return decisions
    }
}
