import Foundation

/// 自動備援引擎(#1271、ADR-0033):一台主機的連線方式(依優先序)與「現在該試哪一組」的純值狀態機。
///
/// 不碰連線也不讀時鐘:呼叫端把事件(連上、失敗、掉線)與當下時間交進來,引擎回「換到哪一組」。
/// 規則:
/// - 關閉(或只有一組)時只用目前使用那組,任何事件都不換路,行為與沒有備援時完全一致。
/// - 開啟時,每次重新建立連線(`init`、連上之後掉線的 `noteConnectionLost`、手動 `switchBack`)依優先序從第一個可用的那組開始試。
/// - 該組連續 `failureThreshold` 次連不上(撥號失敗、welcome 逾時、主機沉默)、或「連線中」超過 15 秒(`stuck`)就換下一組;
///   換路後新舊兩組的次數都歸零。
/// - **不在連線中途回切**:連上之後只有 `noteConnectionLost`(連線已經掉了、要重新建立)才會回到優先序第一組。
/// - 身分不符的組一律擋下、不再選到;中繼額度用完或裝置已滿的組在恢復時間前不可用;
///   沒同意備援到中繼時中繼那組不列入。
/// - 還沒有已記下的主機身分(沒有東西可比對)時不自動換路:換過去的那組只能靠第一次看到的身分,等於沒有驗證。
public struct ConnectionFailoverEngine: Sendable, Equatable {
    /// 連續幾次連不上才換到下一組。
    public static let failureThreshold = 2

    public struct Path: Sendable, Equatable {
        public var id: ConnectionID
        public var isRelay: Bool

        public init(id: ConnectionID, isRelay: Bool) {
            self.id = id
            self.isRelay = isRelay
        }
    }

    public enum Failure: Sendable, Equatable {
        /// 撥號失敗、welcome 逾時、主機沉默(三者對引擎都是「這組連不上」,連續 2 次才換)。
        case connectFailed
        /// 「連線中」超過 15 秒(`HostUpdates.stuckThreshold`):立刻換。
        case stuck
        /// 主機身分和已記下的不一樣:擋下這組。
        case identityMismatch
        /// 中繼額度用完或裝置已滿:到 `retryAfter` 之前不可用。
        case relayLimit(retryAfter: Date)
        /// 這組在這支裝置還沒配對(沒有裝置權杖):換過去只會卡在要配對,所以跳過。
        case needsPairing
    }

    public enum SkipReason: Sendable, Equatable {
        case identityMismatch
        case relayLimit
        case needsPairing
    }

    public enum Decision: Sendable, Equatable {
        /// 維持現在這組。
        case stay
        case switched(to: ConnectionID, from: ConnectionID)
        /// 沒有任何可用的組(全部被擋或不可用);維持現在這組。
        case noneAvailable
        /// 該換了,但還沒有已記下的主機身分、無從比對,所以不換。
        case unverifiedIdentity
    }

    public private(set) var paths: [Path]
    public private(set) var enabled: Bool
    public private(set) var allowsRelay: Bool
    public private(set) var active: ConnectionID
    private var failures: [ConnectionID: Int] = [:]
    private var blocked: Set<ConnectionID> = []
    private var unavailableUntil: [ConnectionID: Date] = [:]
    private var wasConnected = false
    private var unpaired: Set<ConnectionID>
    /// 從上次連上以來換了幾次路(連上歸零):全部連不上時用來讓換路越來越慢,不要兩組輪流狂撥。
    private var consecutiveSwitches = 0

    /// - Parameters:
    ///   - configuredCurrent: 使用者指定的「目前使用」:關閉備援(或只有一組)時就是用它;開啟時只在完全沒有可用組時退回它。
    ///   - startingAt: 不從優先序第一組開始、改從這組開始(連線中途改設定、使用者手動指定目前使用時,不打斷正在用的那條);不在 `paths` 裡就忽略。
    public init(
        paths: [Path], enabled: Bool, allowsRelay: Bool, configuredCurrent: ConnectionID, now: Date, startingAt: ConnectionID? = nil,
        unpairedPaths: Set<ConnectionID> = []
    ) {
        self.paths = paths
        unpaired = unpairedPaths
        self.enabled = enabled && paths.count >= 2
        self.allowsRelay = allowsRelay
        active = configuredCurrent
        if self.enabled {
            if let startingAt, paths.contains(where: { $0.id == startingAt }) {
                active = startingAt
            } else if let first = firstEligible(now: now) {
                active = first
            }
        }
    }

    /// 目前被跳過的組與原因(給畫面說明)。
    public var skipped: [ConnectionID: SkipReason] {
        var result: [ConnectionID: SkipReason] = [:]
        for id in unavailableUntil.keys { result[id] = .relayLimit }
        for id in blocked { result[id] = .identityMismatch }
        for id in unpaired { result[id] = .needsPairing }
        return result
    }

    /// 優先序第一個還能用的組(不看時間;狀態卡的「切回 X」用)。
    public var preferred: ConnectionID? {
        paths.first { isEligible($0, now: .distantPast) }?.id
    }

    /// 從上次連上以來已經試過幾組(現在這組加上已經換走的,最多是設定的組數);「連不上(已試 N 種)」用(#1270)。
    public var triedSinceConnected: Int {
        min(consecutiveSwitches + 1, max(paths.count, 1))
    }

    /// 備援中:開著、而且現在用的不是優先序第一個可用的組。
    public var isFailedOver: Bool {
        enabled && preferred.map { $0 != active } ?? false
    }

    public mutating func noteConnected() {
        failures[active] = 0
        wasConnected = true
        consecutiveSwitches = 0
    }

    /// 剛換路後,建立新連線前要先等多久:第一輪(每個可用的組各試一次)不等,繞回來之後從 5 秒起倍增、上限 60 秒。
    /// 沒有它,全部連不上時兩組會輪流無節流地撥號(新連線的退避從頭算,中繼那組還耗額度)。
    public var switchDelay: Duration {
        let round = max(paths.count, 1)   // 設定的組數(不隨被擋下的組變動)
        let extra = consecutiveSwitches - round
        guard extra >= 0 else { return .zero }
        return .seconds(min(5 << min(extra, 4), 60))
    }

    /// 連上過的連線掉了、要重新建立:從優先序第一組重來。沒連上過(失敗中)的不算,免得一直被重置回第一組。
    public mutating func noteConnectionLost(now: Date) -> Decision {
        guard wasConnected else { return .stay }
        wasConnected = false
        guard enabled else { return .stay }
        failures = [:]
        guard let first = firstEligible(now: now), first != active else { return .stay }
        return move(to: first)
    }

    /// 使用者按「切回」:清掉次數,從優先序第一組重來。
    public mutating func switchBack(now: Date) -> Decision {
        failures = [:]
        wasConnected = false
        consecutiveSwitches = 0
        guard enabled, let first = firstEligible(now: now), first != active else { return .stay }
        return move(to: first)
    }

    public mutating func noteFailure(_ failure: Failure, identityPinned: Bool, now: Date) -> Decision {
        guard enabled else { return .stay }
        switch failure {
        case .connectFailed:
            failures[active, default: 0] += 1
            guard failures[active, default: 0] >= Self.failureThreshold else { return .stay }
            if let rewound = rewindIfWasConnected(now: now) { return rewound }
        case .stuck:
            if let rewound = rewindIfWasConnected(now: now) { return rewound }
        case .needsPairing:
            unpaired.insert(active)
        case .identityMismatch:
            blocked.insert(active)
        case .relayLimit(let retryAfter):
            unavailableUntil[active] = retryAfter
        }
        guard let target = nextEligible(after: active, now: now) else {
            failures[active] = 0
            return isEligible(path(active), now: now) ? .stay : .noneAvailable
        }
        guard identityPinned else {
            failures[active] = 0
            return .unverifiedIdentity
        }
        return move(to: target)
    }

    /// 連上過的連線現在確定連不上了(連續失敗達門檻或卡住):這是重新建立連線,從優先序第一組重來。
    private mutating func rewindIfWasConnected(now: Date) -> Decision? {
        guard wasConnected else { return nil }
        wasConnected = false
        failures = [:]
        guard let first = firstEligible(now: now), first != active else { return nil }
        return move(to: first)
    }

    private mutating func move(to target: ConnectionID) -> Decision {
        consecutiveSwitches += 1
        let from = active
        failures[from] = 0
        failures[target] = 0
        active = target
        return .switched(to: target, from: from)
    }

    private func path(_ id: ConnectionID) -> Path { paths.first { $0.id == id } ?? Path(id: id, isRelay: false) }

    private func isEligible(_ path: Path, now: Date) -> Bool {
        if blocked.contains(path.id) || unpaired.contains(path.id) { return false }
        if path.isRelay && !allowsRelay { return false }
        if let until = unavailableUntil[path.id], until > now { return false }
        return true
    }

    private func firstEligible(now: Date) -> ConnectionID? {
        paths.first { isEligible($0, now: now) }?.id
    }

    /// 優先序裡 `id` 之後的下一個可用組;後面都沒有就繞回前面(不含 `id` 自己)。
    private func nextEligible(after id: ConnectionID, now: Date) -> ConnectionID? {
        guard let index = paths.firstIndex(where: { $0.id == id }) else { return firstEligible(now: now) }
        let ordered = paths[(index + 1)...] + paths[..<index]
        return ordered.first { isEligible($0, now: now) }?.id
    }
}
