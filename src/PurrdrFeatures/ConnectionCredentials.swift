import Foundation
import Observation
import PurrdrCore
import Synchronization

/// 這一組連線方式附帶的憑證(#1383):中繼的 app 金鑰;HTTPS 與 SSH 沒有。
struct CredentialAttachments: Sendable, Equatable {
    var relayAppKey: String?

    static let none = CredentialAttachments()
    static func relay(appKey: String) -> CredentialAttachments { CredentialAttachments(relayAppKey: appKey) }
}

/// 主機核發給這一組的憑證(配對、重新配對、換中繼服務拿到的)。
struct IssuedCredential: Sendable {
    var deviceToken: String
    var attachments: CredentialAttachments = .none
    /// 主機身分跟著每一組走(#1379 鋪路;目前主機身分仍存在主機層級,這裡只是帶著)。
    var identityPin: HostKeyFingerprint?
}

/// 要退役的舊權杖,連同「用哪一組連線方式去撤銷」(#1379:只經那一組自己的連線方式)。
struct RetiringCredential: Sendable {
    var slot: ConnectionSlot
    var token: String
    /// 撤銷時連過去的那一組設定:舊的,或換新之後的(換中繼服務時用**新**中繼連線帶**舊**權杖,仍是同一種方式)。
    var via: HostConfiguration.Connection
    var attachments: CredentialAttachments = .none
    /// OpenSSH 撤銷要開臨時通道用。
    var secret: HostSecret?
    /// 位址還沒重新確認:永不送出權杖。
    var isUnconfirmed = false
    /// 還在等核准的 HTTPS 配對:主機一律拒絕撤銷,自己 10 分鐘後作廢。
    var isPendingApproval = false
}

/// 撤銷工作。可取消:取消時要關掉臨時連線。
typealias RevocationWork = @Sendable () async throws -> Void

enum RevocationPlan: Sendable {
    case attempt(RevocationWork)
    case notNeeded(RetirementOutcome)
    case unavailable(OrphanReason)
}

/// 寫入附屬憑證之後的補償(還原舊值)。
struct Compensation {
    var undo: @MainActor () -> Void
    static let none = Compensation(undo: {})
}

/// 一種連線方式在憑證生命週期上的差異(Strategy)。新增第五種連線方式 = 一個實作加 registry 一行;
/// 引擎與呼叫端不改。一個 adapter 只看得到自己這一組(#1379)。
@MainActor
protocol CredentialAdapter {
    /// 撥號互斥:這一組撥號時用的鍵(撥號許可看它)。`nil` = 不互斥(HTTPS 撤銷是獨立的請求、SSH 臨時橋接各自一條)。
    func exclusivityKey(for slot: ConnectionSlot) -> ExclusivityKey?
    /// 撤銷這把權杖的連線會用的鍵:與 `exclusivityKey(for: slot)` 相同才會與這組的主連線互踢(中繼:同一把 app 金鑰的值)。
    func exclusivityKey(forRevoking credential: RetiringCredential) -> ExclusivityKey?
    /// 同一種方式內,改設定之後舊權杖還能不能用(取代 `HostConnectionFlow.tokenSurvives`)。種類不同由模組判定一律不能。
    func credentialSurvives(from old: HostConfiguration.Connection, to new: HostConfiguration.Connection) -> Bool
    /// 寫入這組的附屬憑證,回傳補償。權杖本身由模組寫。
    func stageAttachments(_ attachments: CredentialAttachments, at slot: ConnectionSlot) throws -> Compensation
    /// 用這一組自己的連線方式撤銷。沒有可用管道回 `.unavailable`(模組記成孤兒,不再無聲略過)。
    func revocation(for credential: RetiringCredential, reason: RetirementReason) -> RevocationPlan
}

extension CredentialAdapter {
    func exclusivityKey(forRevoking credential: RetiringCredential) -> ExclusivityKey? { exclusivityKey(for: credential.slot) }
    func stageAttachments(_ attachments: CredentialAttachments, at slot: ConnectionSlot) throws -> Compensation { .none }
}

/// 唯一一個對 `ConnectionMethod` 的 exhaustive switch 的所在:`adapter(for:)`。
struct CredentialAdapterRegistry {
    var adapter: @MainActor (HostConfiguration.ConnectionMethod) -> any CredentialAdapter

    @MainActor
    func adapter(for method: HostConfiguration.ConnectionMethod) -> any CredentialAdapter { adapter(method) }
}

/// 一次退役的把手:`outcome` 在期限內一定會有。
@MainActor
final class Retirement {
    let slot: ConnectionSlot
    private var result: RetirementOutcome?
    private var waiters: [CheckedContinuation<RetirementOutcome, Never>] = []

    init(slot: ConnectionSlot) { self.slot = slot }

    var settledOutcome: RetirementOutcome? { result }

    var outcome: RetirementOutcome {
        get async {
            if let result { return result }
            return await withCheckedContinuation { waiters.append($0) }
        }
    }

    fileprivate func settle(_ outcome: RetirementOutcome) {
        guard result == nil else { return }
        result = outcome
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume(returning: outcome) }
    }
}

enum CredentialInstallError: Error, Equatable {
    /// 寫入後讀回的權杖與寫入的不同(Keychain 沒有真的寫進去)。
    case readBackMismatch
}

/// 連線方式的憑證生命週期(#1383、設計 B):配對取得與換新(Saga)、退役舊權杖、撥號許可,七條規則各只有一份實作。
/// 每種連線方式的差異放在 `CredentialAdapter`;撤銷的規則在 PurrdrCore 的 `TokenRetirementEngine`(純值狀態機),這裡只執行它的決策。
@MainActor
@Observable
final class ConnectionCredentials {
    /// 可能還留著沒人用的已配對裝置的主機(撤銷不成功):主機服務頁的「已配對裝置」提示。使用者撤銷任一筆後 `acknowledgeOrphan`。
    private(set) var possibleOrphans: Set<UUID> = []
    /// 整台主機被刪除時沒能撤銷的次數(主機已不在列表上,所以不能掛在主機上):設定的主機清單提示一次。
    private(set) var unrevokedRemovedHostCount = 0

    @ObservationIgnored private let store: any DeviceTokenStore
    @ObservationIgnored private let adapters: CredentialAdapterRegistry
    @ObservationIgnored private let slotsOfHost: (UUID) -> [ConnectionID]
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private let leases: DialLeaseTable
    /// 這個實例目前持有的租約鍵:實例被換掉(釋放)時 `deinit` 一併釋放,否則撥號永遠被擋。
    @ObservationIgnored private let heldKeys = Mutex<Set<ExclusivityKey>>([])
    /// 這筆退役會不會與該組的主連線互踢:只有會互踢時,結算才需要重建那組連線。
    @ObservationIgnored private var collides: [TokenRetirementEngine.ID: Bool] = [:]
    @ObservationIgnored private let isInUse: (ConnectionSlot) -> Bool
    @ObservationIgnored private let reconnect: (ConnectionSlot) -> Void
    @ObservationIgnored private var onSettled: ((ConnectionSlot, RetirementReason, RetirementOutcome) -> Void)?
    @ObservationIgnored private var engine: TokenRetirementEngine
    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var works: [TokenRetirementEngine.ID: RevocationWork] = [:]
    @ObservationIgnored private var attempts: [TokenRetirementEngine.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var timers: [TokenRetirementEngine.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var handles: [TokenRetirementEngine.ID: (Retirement, RetirementReason)] = [:]

    /// - Parameters:
    ///   - slotsOfHost: 這台主機目前存著的連線識別(共用權杖檢查掃它們存的權杖)。
    ///   - isInUse: 這一組現在是目前使用,或備援引擎正在用。
    ///   - reconnect: 租約釋放時那組在用,就請呼叫端以新憑證重連。
    init(
        store: any DeviceTokenStore, adapters: CredentialAdapterRegistry, slotsOfHost: @escaping (UUID) -> [ConnectionID],
        sleep: @escaping Sleep = Sleeping.task, deadline: Duration = .seconds(10), leases: DialLeaseTable = DialLeaseTable(),
        isInUse: @escaping (ConnectionSlot) -> Bool = { _ in false }, reconnect: @escaping (ConnectionSlot) -> Void = { _ in },
        onSettled: ((ConnectionSlot, RetirementReason, RetirementOutcome) -> Void)? = nil
    ) {
        self.store = store
        self.adapters = adapters
        self.slotsOfHost = slotsOfHost
        self.sleep = sleep
        self.leases = leases
        self.isInUse = isInUse
        self.reconnect = reconnect
        self.onSettled = onSettled
        engine = TokenRetirementEngine(deadline: deadline)
    }

    deinit {
        for key in heldKeys.withLock({ $0 }) { leases.release(key) }
    }

    // MARK: - 撥號許可

    /// 撥號許可(唯一的撥號閘門):這一組的互斥鍵被退役持有租約時丟 `DialDeferred`(可重試);其他組不受影響。
    func dialPermit(for slot: ConnectionSlot, method: HostConfiguration.ConnectionMethod) throws {
        try leases.checkPermit(adapters.adapter(for: method).exclusivityKey(for: slot))
    }

    // MARK: - 孤兒提示

    func acknowledgeOrphan(on host: UUID) { possibleOrphans.remove(host) }

    func dismissUnrevokedRemovedHostNotice() { unrevokedRemovedHostCount = 0 }

    /// 刪除主機時,目前使用那組由 `HostAdapter.cleanUpAfterRemoval` 收尾、沒撤銷成功:一樣算進刪除主機的提示。
    func noteRemovedHostRevocationFailed() { unrevokedRemovedHostCount += 1 }

    // MARK: - 配對取得與換新(Saga)

    /// 順序由簽章強制(呼叫端寫不反):寫入新權杖與附屬憑證並讀回確認 → `commit`(存主機設定並同步更新記憶體的 hosts)→ 才開始撤銷舊的。
    /// `commit` 或寫入丟錯就補償還原、丟出,**什麼都不撤銷**。舊權杖與新的相同就不退役。
    /// `via` 是新憑證所在的連線;舊權杖預設也經它撤銷(同一台主機換中繼服務:用新連線帶舊權杖),
    /// 舊權杖屬於另一個位址(HTTPS 換了位址重新配對)時用 `retiringVia` 指定舊那組。
    @discardableResult
    func install(
        _ issued: IssuedCredential, at slot: ConnectionSlot, via connection: HostConfiguration.Connection,
        retiringVia: HostConfiguration.Connection? = nil, secret: HostSecret? = nil,
        isUnconfirmed: Bool = false, reason: RetirementReason = .repaired, commit: () throws -> Void
    ) throws -> Retirement? {
        let adapter = adapters.adapter(for: connection.method)
        let previous = (try? store.deviceToken(for: slot.host, connection: slot.connection)) ?? nil
        let compensation = try adapter.stageAttachments(issued.attachments, at: slot)
        do {
            try store.setDeviceToken(issued.deviceToken, for: slot.host, connection: slot.connection)
            guard try store.deviceToken(for: slot.host, connection: slot.connection) == issued.deviceToken else {
                throw CredentialInstallError.readBackMismatch
            }
            try commit()
        } catch {
            try? store.setDeviceToken(previous, for: slot.host, connection: slot.connection)
            compensation.undo()
            throw error
        }
        guard let previous, !previous.isEmpty, previous != issued.deviceToken else { return nil }
        return retire(
            RetiringCredential(
                slot: slot, token: previous, via: retiringVia ?? connection, attachments: issued.attachments, secret: secret,
                isUnconfirmed: isUnconfirmed),
            reason: reason)
    }

    // MARK: - 退役

    /// 退役一把舊權杖。同步完成:這一組的鍵清掉(它存的就是這把)、租約取得;撤銷在背景、有期限。永不丟錯。
    @discardableResult
    func retire(_ credential: RetiringCredential, reason: RetirementReason) -> Retirement {
        let slot = credential.slot
        if let stored = (try? store.deviceToken(for: slot.host, connection: slot.connection)) ?? nil, stored == credential.token {
            try? store.setDeviceToken(nil, for: slot.host, connection: slot.connection)
        }
        let adapter = adapters.adapter(for: credential.via.method)
        // 共用權杖:同主機其他組存著同一把,撤銷會把它們一起登出(由模組讀存檔判斷,呼叫端不傳旗標)。
        // 整台刪除(`.hostRemoved`)時所有組都要清掉,共用只是「同一把撤銷一次」(由呼叫端去重),不能因共用就全都不撤銷。
        let isShared = reason != .hostRemoved && slotsOfHost(slot.host).contains { other in
            other != slot.connection && ((try? store.deviceToken(for: slot.host, connection: other)) ?? nil) == credential.token
        }
        var plan = TokenRetirementEngine.Plan.attempt
        var work: RevocationWork?
        // 共用或位址未確認時引擎一定不撤銷:不向 adapter 要撤銷工作(也就不會建出連線)。
        if !isShared, !credential.isUnconfirmed {
            if credential.isPendingApproval {
                plan = .notNeeded(.expiresOnHost)
            } else {
                switch adapter.revocation(for: credential, reason: reason) {
                case .attempt(let run): work = run
                case .notNeeded(let outcome): plan = .notNeeded(outcome)
                case .unavailable(let orphan): plan = .unavailable(orphan)
                }
            }
        }
        let id = nextID
        nextID += 1
        let handle = Retirement(slot: slot)
        handles[id] = (handle, reason)
        collides[id] = adapter.exclusivityKey(forRevoking: credential) == adapter.exclusivityKey(for: slot)
        works[id] = work
        let request = TokenRetirementEngine.Request(
            slot: slot, token: credential.token, exclusivityKey: adapter.exclusivityKey(forRevoking: credential), isShared: isShared,
            isUnconfirmed: credential.isUnconfirmed, plan: plan)
        var duplicate: Retirement?
        apply(engine.handle(.retire(id, request)), duplicate: &duplicate)
        if let duplicate {
            handles[id] = nil
            works[id] = nil
            return duplicate
        }
        return handle
    }

    // MARK: - 常用情境的簡便入口(薄包裝)

    /// 編輯時換掉了一組連線方式:種類不同,或同種但舊權杖不再能用,就退役舊的(位址可信時請主機撤銷)。
    @discardableResult
    func replace(
        at slot: ConnectionSlot, from old: HostConfiguration.Connection, to new: HostConfiguration.Connection, secret: HostSecret?,
        isUnconfirmed: Bool
    ) -> Retirement? {
        guard Self.family(old) != Self.family(new) || !adapters.adapter(for: old.method).credentialSurvives(from: old, to: new),
            let token = (try? store.deviceToken(for: slot.host, connection: slot.connection)) ?? nil
        else { return nil }
        return retire(
            RetiringCredential(slot: slot, token: token, via: old, secret: secret, isUnconfirmed: isUnconfirmed), reason: .replaced)
    }

    /// 權杖不跨種類沿用(#1379);Tailscale SSH 與 OpenSSH 同屬 SSH(同一台主機的橋接權杖沿用)。
    private static func family(_ connection: HostConfiguration.Connection) -> Int {
        switch connection {
        case .https: 0
        case .tailscaleSSH, .openSSH: 1
        case .relay: 2
        }
    }

    /// 刪除一組連線方式或整台主機的一組:讀這組存的權杖並退役。沒有權杖什麼都不做。
    @discardableResult
    func remove(
        at slot: ConnectionSlot, connection: HostConfiguration.Connection, secret: HostSecret?, attachments: CredentialAttachments = .none,
        isUnconfirmed: Bool, reason: RetirementReason = .connectionRemoved
    ) -> Retirement? {
        guard let token = (try? store.deviceToken(for: slot.host, connection: slot.connection)) ?? nil else { return nil }
        return retire(
            RetiringCredential(
                slot: slot, token: token, via: connection, attachments: attachments, secret: secret, isUnconfirmed: isUnconfirmed),
            reason: reason)
    }

    /// 剛拿到、不會存下的權杖(取消未存的配對、配對到別台主機):撤銷後丟棄,本機不留。
    @discardableResult
    func discard(
        token: String, at slot: ConnectionSlot, via connection: HostConfiguration.Connection, attachments: CredentialAttachments = .none,
        isPendingApproval: Bool = false, reason: RetirementReason
    ) -> Retirement {
        retire(
            RetiringCredential(
                slot: slot, token: token, via: connection, attachments: attachments, isPendingApproval: isPendingApproval),
            reason: reason)
    }

    // MARK: - 執行引擎的決策

    private func send(_ event: TokenRetirementEngine.Event) {
        var ignored: Retirement?
        apply(engine.handle(event), duplicate: &ignored)
    }

    private func apply(_ decisions: [TokenRetirementEngine.Decision], duplicate: inout Retirement?) {
        for decision in decisions {
            switch decision {
            case .acquireLease(let key):
                heldKeys.withLock { _ = $0.insert(key) }
                leases.acquire(key)
            case .releaseLease(let key):
                heldKeys.withLock { _ = $0.remove(key) }
                leases.release(key)
            case .start(let id, let deadline): start(id, deadline: deadline)
            case .cancel(let id): attempts[id]?.cancel()
            case .settled(let id, let outcome): settle(id, outcome)
            case .reconnect(let slot): reconnect(slot)
            case .duplicate(let existing): duplicate = handles[existing]?.0
            }
        }
    }

    private func start(_ id: TokenRetirementEngine.ID, deadline: Duration) {
        guard let work = works[id], let slot = handles[id]?.0.slot else { return }
        attempts[id] = Task { [weak self] in
            do {
                try await work()
                self?.send(.attemptSucceeded(id, inUse: self?.affectsRunningConnection(id, slot) ?? false))
            } catch {
                let code = error is CancellationError ? "cancelled" : String(describing: type(of: error))
                self?.send(.attemptFailed(id, code: code, inUse: self?.affectsRunningConnection(id, slot) ?? false))
            }
        }
        let sleep = sleep
        timers[id] = Task { [weak self] in
            do { try await sleep(deadline) } catch { return }
            self?.send(.deadlineReached(id, inUse: self?.affectsRunningConnection(id, slot) ?? false))
        }
    }

    /// 結算時要不要重建這組連線:這組在用,而且撤銷用的鍵與它的主連線相同(不同就沒踢過它,不必重建)。
    private func affectsRunningConnection(_ id: TokenRetirementEngine.ID, _ slot: ConnectionSlot) -> Bool {
        (collides[id] ?? false) && isInUse(slot)
    }

    private func settle(_ id: TokenRetirementEngine.ID, _ outcome: RetirementOutcome) {
        timers[id]?.cancel()
        timers[id] = nil
        attempts[id] = nil
        works[id] = nil
        collides[id] = nil
        guard let (handle, reason) = handles[id] else { return }
        handles[id] = nil
        if case .orphaned = outcome {
            if reason == .hostRemoved { unrevokedRemovedHostCount += 1 } else { possibleOrphans.insert(handle.slot.host) }
        }
        handle.settle(outcome)
        onSettled?(handle.slot, reason, outcome)
    }
}
