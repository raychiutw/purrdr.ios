import Crypto
import Foundation

/// 一組連線方式的位置:主機 × 連線識別(ADR-0034)。權杖、退役狀態都以它為鍵。
public struct ConnectionSlot: Hashable, Sendable {
    public let host: UUID
    public let connection: ConnectionID

    public init(host: UUID, connection: ConnectionID) {
        self.host = host
        self.connection = connection
    }
}

/// 撥號時帶的「我是誰」:哪一組、什麼連線方式(撥號閘門依連線方式找 adapter,由它宣告要不要互斥)。
public struct ConnectionRef: Hashable, Sendable {
    public let slot: ConnectionSlot
    public let method: HostConfiguration.ConnectionMethod

    public init(slot: ConnectionSlot, method: HostConfiguration.ConnectionMethod) {
        self.slot = slot
        self.method = method
    }
}

/// 連線方式的憑證家族:同一家族內設定改了舊權杖才可能沿用(Tailscale SSH 與 OpenSSH 同屬 SSH)。
public enum CredentialFamily: Sendable {
    case https, ssh, relay
}

/// 撥號互斥鍵(#1383):同一把鍵同一時間只能有一條連線。
/// 中繼是 app 金鑰(同一把金鑰的第二條連線,中繼會以 4000 取代前一條);HTTPS 與 SSH 沒有。
/// 鍵只看「實際用的那把 app 金鑰的值」(雜湊):撤銷用的金鑰與主連線不同(例如丟掉別台主機的權杖),就不互踢、不必鎖。
public enum ExclusivityKey: Hashable, Sendable {
    case relayAppKey(host: UUID, fingerprint: KeyFingerprint)

    /// 這台主機、這把 app 金鑰(以值的 SHA-256 前 8 bytes 區分,不存金鑰本身)。
    public static func relayAppKey(host: UUID, value: String) -> ExclusivityKey {
        .relayAppKey(host: host, fingerprint: KeyFingerprint(of: value))
    }
}

/// 金鑰值的指紋(SHA-256 前 8 bytes 的十六進位):只用來比對「是不是同一把」,不能還原金鑰。
public struct KeyFingerprint: Hashable, Sendable {
    public let rawValue: String

    /// 直接給指紋字串(測試以標籤區分不同的金鑰)。
    public init(rawValue: String) { self.rawValue = rawValue }

    public init(of value: String) {
        rawValue = SHA256.hash(data: Data(value.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// 撥號閘門:傳輸層取憑證前先問它。沒有互斥或沒有租約就立刻返回;被退役持有的租約擋下就**等到釋放**(可取消),
/// 不丟錯、不靠別人重連。互斥鍵由 adapter 宣告,傳輸層看不到它。
public protocol DialGating: Sendable {
    func permit(_ ref: ConnectionRef) async throws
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

/// 各種退役原因的撤銷期限:一般 10 秒;刪除主機還要先清推播配對與還原公鑰,給 20 秒。
public struct RetirementPolicy: Sendable {
    public var deadline: @Sendable (RetirementReason) -> Duration

    public init(deadline: @escaping @Sendable (RetirementReason) -> Duration) {
        self.deadline = deadline
    }

    public static let standard = RetirementPolicy { reason in reason == .hostRemoved ? .seconds(20) : .seconds(10) }
}

/// 權杖退役的規則(#1383),寫成純值狀態機,形狀同 `ConnectionFailoverEngine`:
/// 輸入事件、輸出決策,**不碰連線也不讀時鐘**(期限到了由執行器送 `deadlineReached`);執行器只執行決策。
///
/// 規則:共用權杖不撤銷、位址未確認不送、沒有撤銷管道一律孤兒;**排程只有一條**——同 slot 或同互斥鍵的退役依到達順序排隊,
/// 其餘並行;租約 = 互斥鍵的計數(入列到結算),最後一筆結算才釋放;期限到就取消不等、晚到的結果丟掉。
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
        /// `nil` = 沒有權杖、只做清理(例:刪除 SSH 主機時還原公鑰)。
        public var token: String?
        public var exclusivityKey: ExclusivityKey?
        /// 同主機另一組存著同一把權杖(撤銷會把那一組一起登出)。
        public var isShared: Bool
        public var isUnconfirmed: Bool
        public var plan: Plan
        public var deadline: Duration
        /// 同一次呼叫送進來的一批退役(整台刪除的每一組):批內同一把權杖共用第一筆的結果,**即使第一筆已經結算**。
        public var batch: Int?

        public init(
            slot: ConnectionSlot, token: String?, exclusivityKey: ExclusivityKey?, isShared: Bool, isUnconfirmed: Bool, plan: Plan,
            deadline: Duration, batch: Int? = nil
        ) {
            self.batch = batch
            self.slot = slot
            self.token = token
            self.exclusivityKey = exclusivityKey
            self.isShared = isShared
            self.isUnconfirmed = isUnconfirmed
            self.plan = plan
            self.deadline = deadline
        }
    }

    public enum Event: Equatable, Sendable {
        case retire(ID, Request)
        case attemptSucceeded(ID)
        case attemptFailed(ID, code: String)
        case deadlineReached(ID)
        /// 這一批送完了:忘掉批內的權杖紀錄。
        case endBatch(Int)
    }

    /// 重複退役的查詢結果:共用的那一筆,以及它已結算時的結果(還在進行中是 `nil`)。
    public struct Duplicate: Equatable, Sendable {
        public var id: ID
        public var settled: RetirementOutcome?

        public init(id: ID, settled: RetirementOutcome?) {
            self.id = id
            self.settled = settled
        }
    }

    public enum Decision: Equatable, Sendable {
        case start(ID, deadline: Duration)
        case cancel(ID)
        case settled(ID, RetirementOutcome)
        /// 這把鍵的租約歸零:等著撥號的可以前進。
        case releaseLease(ExclusivityKey)
        /// 同主機同權杖已經在退役中:共用那一筆,不重複撤銷。
        case duplicate(of: ID)
    }

    /// 還沒結算的退役,依到達順序。
    private var order: [ID] = []
    private var entries: [ID: Request] = [:]
    private var started: Set<ID> = []
    private var leases: [ExclusivityKey: Int] = [:]
    /// 批內已出現的權杖(批次 → 權杖 → 那一筆與它的結果),批次結束才忘。
    private var batches: [Int: [String: Duplicate]] = [:]

    public init() {}

    /// 這把鍵現在是否被退役持有(撥號閘門要等)。
    public func isLeased(_ key: ExclusivityKey) -> Bool { (leases[key] ?? 0) > 0 }

    public mutating func handle(_ event: Event) -> [Decision] {
        switch event {
        case .retire(let id, let request): return retire(id, request)
        case .attemptSucceeded(let id): return finish(id, outcome: .revoked, cancels: false)
        case .attemptFailed(let id, let code): return finish(id, outcome: .orphaned(.failed(code: code)), cancels: false)
        case .deadlineReached(let id): return finish(id, outcome: .orphaned(.deadlineExceeded), cancels: true)
        case .endBatch(let batch):
            batches[batch] = nil
            return []
        }
    }

    /// 同主機、同權杖已經在退役的那一筆(重複退役共用它,不重複撤銷)——**唯一**判斷重複的地方:
    /// 還沒結算的一律算;同一批(`batch`)裡已經結算的也算(整台刪除的下一組不會因為前一組剛好結算就再撤銷一次)。
    public func duplicate(host: UUID, token: String, batch: Int?) -> Duplicate? {
        if let id = order.first(where: { entries[$0]?.slot.host == host && entries[$0]?.token == token }) {
            return Duplicate(id: id, settled: nil)
        }
        if let batch, let seen = batches[batch]?[token] { return seen }
        return nil
    }

    private mutating func retire(_ id: ID, _ request: Request) -> [Decision] {
        if let token = request.token, let existing = duplicate(host: request.slot.host, token: token, batch: request.batch) {
            return [.duplicate(of: existing.id)]
        }
        let decisions = admit(id, request)
        if let batch = request.batch, let token = request.token {
            let settled = decisions.compactMap { decision -> RetirementOutcome? in
                if case .settled(id, let outcome) = decision { outcome } else { nil }
            }.first
            batches[batch, default: [:]][token] = Duplicate(id: id, settled: settled)
        }
        return decisions
    }

    private mutating func admit(_ id: ID, _ request: Request) -> [Decision] {
        if request.isShared { return [.settled(id, .keptShared)] }
        if request.isUnconfirmed { return [.settled(id, .orphaned(.hostUnconfirmed))] }
        switch request.plan {
        case .notNeeded(let outcome): return [.settled(id, outcome)]
        case .unavailable(let reason): return [.settled(id, .orphaned(reason))]
        case .attempt: break
        }
        entries[id] = request
        order.append(id)
        if let key = request.exclusivityKey { leases[key, default: 0] += 1 }
        return startEligible()
    }

    /// 進行中的退役才會被結果或期限結算;排隊中、已結算與不認得的 id 一律丟掉。
    private mutating func finish(_ id: ID, outcome: RetirementOutcome, cancels: Bool) -> [Decision] {
        guard let request = entries[id], started.contains(id) else { return [] }
        entries[id] = nil
        started.remove(id)
        order.removeAll { $0 == id }
        if let batch = request.batch, let token = request.token { batches[batch]?[token]?.settled = outcome }
        var decisions: [Decision] = cancels ? [.cancel(id)] : []
        decisions.append(.settled(id, outcome))
        if let key = request.exclusivityKey {
            let remaining = (leases[key] ?? 1) - 1
            if remaining > 0 {
                leases[key] = remaining
            } else {
                leases[key] = nil
                decisions.append(.releaseLease(key))
            }
        }
        return decisions + startEligible()
    }

    /// 依到達順序:前面沒有衝突(同 slot 或同鍵)的未結算退役,才開始。
    private mutating func startEligible() -> [Decision] {
        var decisions: [Decision] = []
        for (index, id) in order.enumerated() where !started.contains(id) {
            guard let request = entries[id] else { continue }
            let blocked = order[..<index].contains { earlier in
                guard let other = entries[earlier] else { return false }
                return other.slot == request.slot || (request.exclusivityKey != nil && other.exclusivityKey == request.exclusivityKey)
            }
            if !blocked {
                started.insert(id)
                decisions.append(.start(id, deadline: request.deadline))
            }
        }
        return decisions
    }
}
