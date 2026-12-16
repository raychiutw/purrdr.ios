import Foundation
import Observation
import PurrdrCore
import Synchronization

/// 這一組連線方式附帶的憑證(#1383):中繼的 app 金鑰;HTTPS 與 SSH 沒有。
package struct CredentialAttachments: Sendable, Equatable {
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

/// 刪除主機時,目前使用那組的退役順便要做的清理:推播配對(adapter 看這台主機有沒有配對)與還原用密碼加進去的公鑰。
/// 清理要用這把權杖開連線才能做,所以與撤銷在同一個工作、同一條臨時連線、同一個期限裡。
package struct HostCleanup: Sendable, Equatable {
    var restoresDeviceKey: Bool
}

/// 要退役的舊權杖,連同「用哪一組連線方式去撤銷」(#1379:只經那一組自己的連線方式)。
package struct RetiringCredential: Sendable {
    var slot: ConnectionSlot
    /// `nil` = 沒有權杖,只做清理(例:刪除 SSH 主機時還原公鑰,權杖用臨時配對)。
    var token: String?
    /// 撤銷時連過去的那一組設定:舊的,或換新之後的(換中繼服務時用**新**中繼連線帶**舊**權杖,仍是同一種方式)。
    var via: HostConfiguration.Connection
    /// 這台主機(名稱、作業系統、其他組):adapter 開臨時連線與判斷共用權杖用;還沒存下的新主機沒有。
    var host: HostConfiguration?
    var attachments: CredentialAttachments = .none
    /// OpenSSH 撤銷要開臨時通道用。
    var secret: HostSecret?
    /// 位址還沒重新確認:永不送出權杖。
    var isUnconfirmed = false
    /// 還在等核准的 HTTPS 配對:主機一律拒絕撤銷,自己 10 分鐘後作廢。
    var isPendingApproval = false
    var cleanup: HostCleanup?

    /// 「這一組當成目前使用」的單組設定(撤銷經過的連線換成 `via`)。
    var singleConfiguration: HostConfiguration {
        guard let host else { return HostConfiguration(id: slot.host, name: "", connection: via) }
        let replaced = host.connections.contains { $0.id == slot.connection }
            ? host.replacingConnection(slot.connection, with: via)
            : host.addingConnection(via, id: slot.connection)
        return replaced.selectingConnection(slot.connection)
    }
}

/// 撤銷工作在背景留下的結果:刪除主機時沒能還原的裝置公鑰(要告訴使用者手動清除)。
/// 工作開始前就放進「最壞情況」的值,做成功才清掉——期限到、取消時它仍在,不會因為被取消就漏提示。
package final class RevocationSink: Sendable {
    private let value: Mutex<DeviceKeyLeftBehind?>

    init(deviceKeyLeftBehind: DeviceKeyLeftBehind? = nil) { value = Mutex(deviceKeyLeftBehind) }

    var deviceKeyLeftBehind: DeviceKeyLeftBehind? {
        get { value.withLock { $0 } }
        set { value.withLock { $0 = newValue } }
    }
}

/// 撤銷工作。可取消:取消時要關掉臨時連線。
package typealias RevocationWork = @Sendable (RevocationSink) async throws -> Void

package enum RevocationPlan: Sendable {
    case attempt(RevocationWork, sink: RevocationSink = RevocationSink())
    case notNeeded(RetirementOutcome)
    case unavailable(OrphanReason)
}

/// 寫入附屬憑證之後的補償(還原舊值)。
package struct Compensation {
    var undo: @MainActor () -> Void
    static let none = Compensation(undo: {})
}

/// 一種連線方式在憑證生命週期上的差異(Strategy),**每個與連線方式有關的事實只在 adapter 宣告一次**。
/// 新增第五種連線方式 = 一個實作加 `CredentialAdapters` 一個欄位;引擎、閘門與呼叫端不改。一個 adapter 只看得到自己這一組(#1379)。
@MainActor
package protocol CredentialAdapter {
    /// 憑證家族:同一家族內改設定,舊權杖才可能沿用。
    var family: CredentialFamily { get }
    /// 撥號互斥鍵:`revoking` 為 `nil` 是這一組主連線撥號時用的鍵(撥號閘門問的),給了是撤銷連線實際會用的鍵;
    /// 兩者相同才會互踢(中繼:同一把 app 金鑰的值)。`nil` = 不互斥(HTTPS 撤銷是獨立的請求、SSH 臨時橋接各自一條)。
    func exclusivityKey(for slot: ConnectionSlot, revoking: RetiringCredential?) -> ExclusivityKey?
    /// 同一家族內,改設定之後舊權杖還能不能用。
    func credentialSurvives(from old: HostConfiguration.Connection, to new: HostConfiguration.Connection) -> Bool
    /// 寫入這組的附屬憑證,回傳補償。權杖本身由模組寫。
    func stageAttachments(_ attachments: CredentialAttachments, at slot: ConnectionSlot) throws -> Compensation
    /// 用這一組自己的連線方式撤銷(`credential.cleanup` 有值時先清理再撤銷,同一條臨時連線)。沒有可用管道回 `.unavailable`。
    func revocation(for credential: RetiringCredential, reason: RetirementReason) -> RevocationPlan
    /// 整台主機刪除、所有退役都建好之後:adapter 清掉自己在這台主機上的附屬憑證(中繼:這支裝置的 app 金鑰)。
    func hostRemoved(_ host: UUID)
}

extension CredentialAdapter {
    func stageAttachments(_ attachments: CredentialAttachments, at slot: ConnectionSlot) throws -> Compensation { .none }
    func hostRemoved(_ host: UUID) {}
}

/// 憑證模組內(本檔、`CredentialAdapters`、`RevocationChannels`)唯一一個對 `ConnectionMethod` 的 exhaustive switch 的所在;
/// 憑證模組以外的畫面與連線程式(例如 `HostsModel.transportCode`、`HostConnectionFlow`)依連線方式分支與憑證無關,不受這條限制。正式與測試各給三個 adapter。
package struct CredentialAdapters {
    var https: any CredentialAdapter
    var ssh: any CredentialAdapter
    var relay: any CredentialAdapter

    @MainActor
    func adapter(for method: HostConfiguration.ConnectionMethod) -> any CredentialAdapter {
        switch method {
        case .https: https
        case .tailscaleSSH, .openSSH: ssh
        case .relay: relay
        }
    }

    @MainActor
    var all: [any CredentialAdapter] { [https, ssh, relay] }
}

// MARK: - 執行器 seam

package enum RetirementFinish: Equatable, Sendable {
    case succeeded
    case failed(code: String)
    case deadline
}

/// 撤銷工作的執行器(seam):正式實作用 `Task` 加注入的時鐘,測試用 `ManualRetirementExecutor` 同步驅動,不靠 `Task.yield`。
/// `finish` 每筆最多呼叫一次(之後的結果引擎也會丟掉)。取消時要關掉工作開的臨時連線。
@MainActor
package protocol RetirementExecuting: AnyObject {
    func start(
        _ id: Int, work: @escaping RevocationWork, sink: RevocationSink, deadline: Duration,
        finish: @escaping @MainActor (RetirementFinish) -> Void)
    func cancel(_ id: Int)
    /// 等著撥號的數量變了(模組通知;測試替身據此觀察,正式實作不用理)。
    func noteWaitingDials(_ count: Int)
}

extension RetirementExecuting {
    package func noteWaitingDials(_ count: Int) {}
}

@MainActor
final class TaskRetirementExecutor: RetirementExecuting {
    private let sleep: Sleep
    private var jobs: [Int: [Task<Void, Never>]] = [:]

    init(sleep: @escaping Sleep = Sleeping.task) { self.sleep = sleep }

    func start(
        _ id: Int, work: @escaping RevocationWork, sink: RevocationSink, deadline: Duration,
        finish: @escaping @MainActor (RetirementFinish) -> Void
    ) {
        let attempt = Task { [weak self] in
            let result: RetirementFinish
            do {
                try await work(sink)
                result = .succeeded
            } catch {
                result = .failed(code: error is CancellationError ? "cancelled" : String(describing: type(of: error)))
            }
            self?.complete(id, result, finish)
        }
        let sleep = sleep
        let timer = Task { [weak self] in
            do { try await sleep(deadline) } catch { return }
            self?.complete(id, .deadline, finish)
        }
        jobs[id] = [attempt, timer]
    }

    func cancel(_ id: Int) {
        for task in jobs.removeValue(forKey: id) ?? [] { task.cancel() }
    }

    private func complete(_ id: Int, _ result: RetirementFinish, _ finish: @MainActor (RetirementFinish) -> Void) {
        guard let tasks = jobs.removeValue(forKey: id) else { return }
        for task in tasks { task.cancel() }
        finish(result)
    }
}

// MARK: - 把手與帳本

/// 一次退役的把手:`outcome` 在期限內一定會有。
@MainActor
final class Retirement {
    let slot: ConnectionSlot
    private var result: RetirementOutcome?
    private(set) var deviceKeyLeftBehind: DeviceKeyLeftBehind?
    private var waiters: [CheckedContinuation<RetirementOutcome, Never>] = []

    init(slot: ConnectionSlot) { self.slot = slot }

    var settledOutcome: RetirementOutcome? { result }

    var outcome: RetirementOutcome {
        get async {
            if let result { return result }
            return await withCheckedContinuation { waiters.append($0) }
        }
    }

    fileprivate func settle(_ outcome: RetirementOutcome, deviceKeyLeftBehind: DeviceKeyLeftBehind?) {
        guard result == nil else { return }
        self.deviceKeyLeftBehind = deviceKeyLeftBehind
        result = outcome
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume(returning: outcome) }
    }
}

/// 使用者看得到的孤兒:`hosts` 是可能還留著沒人用的已配對裝置的主機(主機服務頁的提示);
/// `removedHostCount` 是整台主機刪除時沒能撤銷的次數(主機已不在列表上,設定的主機清單提示一次)。
/// 記錄只有模組做;使用者的確認(`acknowledge`、`dismissRemovedNotice`)是帳本自己的操作。
@MainActor
@Observable
final class OrphanLedger {
    private(set) var hosts: Set<UUID> = []
    private(set) var removedHostCount = 0

    /// 使用者在那台主機的已配對裝置撤銷了任何一筆:提示的使命完成。
    func acknowledge(host: UUID) { hosts.remove(host) }

    func dismissRemovedNotice() { removedHostCount = 0 }

    fileprivate func record(host: UUID) { hosts.insert(host) }

    fileprivate func recordRemovedHost() { removedHostCount += 1 }
}

enum CredentialInstallError: Error, Equatable {
    /// 寫入後讀回的權杖與寫入的不同(Keychain 沒有真的寫進去)。
    case readBackMismatch
    /// 傳入的主機在這一組沒有對應 `ConnectionRef` 的連線設定(呼叫端要先把新設定放進主機再交進來)。
    case slotMismatch
}

/// 退役的意圖(唯一入口 `retire(_:)`):呼叫端說「發生了什麼」,規則與順序都在模組裡。
enum RetireIntent {
    /// 編輯時換掉了一組連線方式:種類(家族)不同,或同家族但舊權杖不再能用,才退役。
    case replaced(slot: ConnectionSlot, from: HostConfiguration.Connection, to: HostConfiguration.Connection, secret: HostSecret?, in: HostConfiguration)
    case connectionRemoved(slot: ConnectionSlot, connection: HostConfiguration.Connection, secret: HostSecret?, in: HostConfiguration)
    /// 整台主機刪除:每一組(含目前使用)都走同一條路;`cleanup` 只套在目前使用那組。
    case hostRemoved(HostConfiguration, secret: HostSecret?, cleanup: HostCleanup?)
    /// 剛拿到、不會存下的權杖(取消未存的配對、配對到別台主機):撤銷後丟棄,本機不留。
    case discarded(
        token: String, slot: ConnectionSlot, via: HostConfiguration.Connection, attachments: CredentialAttachments, isPendingApproval: Bool,
        reason: RetirementReason)
}

/// 連線方式的憑證生命週期(#1383、設計 B):配對取得與換新(Saga)、退役舊權杖、撥號閘門,各條規則只有一份實作。
/// 每種連線方式的差異放在 `CredentialAdapter`;排程與租約的規則在 PurrdrCore 的 `TokenRetirementEngine`(純值狀態機),
/// 這裡只執行它的決策。**沒有任何對 `HostsModel` 的回呼**:拓撲(有哪幾組)隨呼叫傳入,撥號端以 `ConnectionRef` 傳入。
@MainActor
@Observable
public final class ConnectionCredentials {
    /// 使用者看得到的孤兒;確認與關掉提示都是帳本自己的操作。
    @ObservationIgnored let orphans = OrphanLedger()

    @ObservationIgnored private let store: any DeviceTokenStore
    @ObservationIgnored private let adapters: CredentialAdapters
    @ObservationIgnored private let executor: any RetirementExecuting
    @ObservationIgnored private let policy: RetirementPolicy
    @ObservationIgnored private var engine = TokenRetirementEngine()
    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var jobs: [TokenRetirementEngine.ID: (work: RevocationWork, sink: RevocationSink)] = [:]
    @ObservationIgnored private var handles: [TokenRetirementEngine.ID: (Retirement, RetirementReason)] = [:]
    @ObservationIgnored private var sinks: [TokenRetirementEngine.ID: RevocationSink] = [:]
    /// 等著撥號的:撥號時這把鍵被租約持有,等租約釋放(`releaseLease` 決策)才前進。
    @ObservationIgnored private var dialWaiters: [UUID: (key: ExclusivityKey, continuation: CheckedContinuation<Void, any Error>)] = [:]

    /// `private`:只有本檔的 `assemble` 建得出來(編譯期保證沒有別的建立處,#1383、ADR-0036)。
    private init(
        store: any DeviceTokenStore, adapters: CredentialAdapters, executor: any RetirementExecuting,
        policy: RetirementPolicy
    ) {
        self.store = store
        self.adapters = adapters
        self.executor = executor
        self.policy = policy
    }

    // MARK: - 撥號閘門

    /// 唯一的撥號閘門:傳輸層取憑證前先問它。
    package var gate: any DialGating { Gate(credentials: self) }

    private func dialWaitersChanged() { executor.noteWaitingDials(dialWaiters.count) }

    private struct Gate: DialGating {
        let credentials: ConnectionCredentials
        func permit(_ ref: ConnectionRef) async throws { try await credentials.permit(ref) }
    }

    private func permit(_ ref: ConnectionRef) async throws {
        guard let key = adapters.adapter(for: ref.method).exclusivityKey(for: ref.slot, revoking: nil) else { return }
        while engine.isLeased(key) { try await waitForRelease(of: key) }
    }

    private func waitForRelease(of key: ExclusivityKey) async throws {
        let waiter = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    dialWaiters[waiter] = (key, continuation)
                    dialWaitersChanged()
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiter(waiter) }
        }
    }

    private func cancelWaiter(_ waiter: UUID) {
        dialWaiters.removeValue(forKey: waiter)?.continuation.resume(throwing: CancellationError())
        dialWaitersChanged()
    }

    private func wake(_ key: ExclusivityKey) {
        for (id, waiter) in dialWaiters where waiter.key == key {
            dialWaiters[id] = nil
            waiter.continuation.resume()
        }
        dialWaitersChanged()
    }

    // MARK: - 配對取得與換新(Saga)

    /// 順序由簽章強制(呼叫端寫不反):寫入新權杖與附屬憑證並讀回確認 → `commit`(存主機設定並同步更新記憶體的 hosts)→ 才開始撤銷舊的。
    /// `commit` 或寫入丟錯就補償還原、丟出,**什麼都不撤銷**。舊權杖與新的相同就不退役。
    /// `via` 是新憑證所在的連線;舊權杖預設也經它撤銷(同一台主機換中繼服務:用新連線帶舊權杖),
    /// 舊權杖屬於另一個位址(HTTPS 換了位址重新配對)時用 `retiringVia` 指定舊那組。`host` 是存檔之後的這台主機(拓撲)。
    @discardableResult
    func install(
        _ issued: IssuedCredential, at ref: ConnectionRef, in host: HostConfiguration,
        retiringVia: HostConfiguration.Connection? = nil, secret: HostSecret? = nil,
        isUnconfirmed: Bool = false, reason: RetirementReason = .repaired, commit: () throws -> Void
    ) throws -> Retirement? {
        let slot = ref.slot
        // 新憑證所在的連線:存檔之後的主機在這一組的設定;`ref` 的連線方式要與它一致。
        guard let connection = host.connections.first(where: { $0.id == slot.connection })?.connection, connection.method == ref.method else {
            throw CredentialInstallError.slotMismatch
        }
        let adapter = adapters.adapter(for: ref.method)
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
        return submit(
            RetiringCredential(
                slot: slot, token: previous, via: retiringVia ?? connection, host: host, attachments: issued.attachments, secret: secret,
                isUnconfirmed: isUnconfirmed),
            reason: reason)
    }

    // MARK: - 退役(唯一入口)

    /// 退役權杖。同步完成:本機的鍵清掉、排進引擎(同一個 slot 或同一把互斥鍵依序);撤銷在背景、有期限。永不丟錯。
    /// 沒有東西要退役(沒有權杖、沒換掉)回空陣列。
    @discardableResult
    func retire(_ intent: RetireIntent) -> [Retirement] {
        switch intent {
        case .replaced(let slot, let old, let new, let secret, let host):
            guard adapters.adapter(for: old.method).family != adapters.adapter(for: new.method).family
                || !adapters.adapter(for: old.method).credentialSurvives(from: old, to: new),
                let token = storedToken(slot)
            else { return [] }
            return [
                submit(
                    RetiringCredential(
                        slot: slot, token: token, via: old, host: host, secret: secret, isUnconfirmed: host.needsReconfirmation),
                    reason: .replaced)
            ]
        case .connectionRemoved(let slot, let connection, let secret, let host):
            guard let token = storedToken(slot) else { return [] }
            return [
                submit(
                    RetiringCredential(
                        slot: slot, token: token, via: connection, host: host, secret: secret, isUnconfirmed: host.needsReconfirmation),
                    reason: .connectionRemoved)
            ]
        case .hostRemoved(let host, let secret, let cleanup):
            let ordered = host.connections.filter { $0.id == host.currentConnectionID } + host.connections.filter { $0.id != host.currentConnectionID }
            var result: [Retirement] = []
            // 同一把權杖存在好幾組:只撤銷一次,其餘組只清本機的鍵、共用同一個把手。
            // 靠引擎的重複判斷不夠——前一筆可能已經結算(引擎裡不再有它)第二筆才建立,所以這裡自己記這一次呼叫處理過的權杖。
            var submitted: [String: Retirement] = [:]
            for entry in ordered {
                let slot = ConnectionSlot(host: host.id, connection: entry.id)
                let isCurrent = entry.id == host.currentConnectionID
                let token = storedToken(slot)
                let entryCleanup = isCurrent ? cleanup : nil
                guard token != nil || entryCleanup != nil else { continue }
                if let token, entryCleanup == nil, let first = submitted[token] {
                    try? store.setDeviceToken(nil, for: slot.host, connection: slot.connection)
                    result.append(first)
                    continue
                }
                let retirement = submit(
                    RetiringCredential(
                        slot: slot, token: token, via: entry.connection, host: host, secret: secret,
                        isUnconfirmed: host.needsReconfirmation, cleanup: entryCleanup),
                    reason: .hostRemoved)
                if let token { submitted[token] = retirement }
                result.append(retirement)
            }
            for adapter in adapters.all { adapter.hostRemoved(host.id) }
            return result
        case .discarded(let token, let slot, let via, let attachments, let pending, let reason):
            return [
                submit(
                    RetiringCredential(slot: slot, token: token, via: via, attachments: attachments, isPendingApproval: pending),
                    reason: reason)
            ]
        }
    }

    private func storedToken(_ slot: ConnectionSlot) -> String? {
        ((try? store.deviceToken(for: slot.host, connection: slot.connection)) ?? nil).flatMap { $0.isEmpty ? nil : $0 }
    }

    private func submit(_ credential: RetiringCredential, reason: RetirementReason) -> Retirement {
        let slot = credential.slot
        if let token = credential.token, storedToken(slot) == token {
            try? store.setDeviceToken(nil, for: slot.host, connection: slot.connection)
        }
        let adapter = adapters.adapter(for: credential.via.method)
        // 同主機同權杖已在處理:直接共用那一筆(不向 adapter 再要一份撤銷工作)。
        if let token = credential.token, let existing = engine.pending(host: slot.host, token: token), let handle = handles[existing]?.0 {
            return handle
        }
        // 共用權杖:同主機其他組存著同一把,撤銷會把它們一起登出(由模組讀存檔判斷,呼叫端不傳旗標)。
        // 整台刪除時所有組都要清掉,共用只是「同一把撤銷一次」(引擎依主機與權杖去重)。
        let isShared = reason != .hostRemoved && credential.token != nil && (credential.host?.connections ?? []).contains { other in
            other.id != slot.connection && storedToken(ConnectionSlot(host: slot.host, connection: other.id)) == credential.token
        }
        var plan = TokenRetirementEngine.Plan.attempt
        var job: (work: RevocationWork, sink: RevocationSink)?
        // 共用或位址未確認時引擎一定不撤銷:不向 adapter 要撤銷工作(也就不會建出連線)。
        if !isShared, !credential.isUnconfirmed {
            if credential.isPendingApproval {
                plan = .notNeeded(.expiresOnHost)
            } else {
                switch adapter.revocation(for: credential, reason: reason) {
                case .attempt(let work, let sink): job = (work, sink)
                case .notNeeded(let outcome): plan = .notNeeded(outcome)
                case .unavailable(let orphan): plan = .unavailable(orphan)
                }
            }
        }
        let id = nextID
        nextID += 1
        let handle = Retirement(slot: slot)
        handles[id] = (handle, reason)
        jobs[id] = job
        let request = TokenRetirementEngine.Request(
            slot: slot, token: credential.token, exclusivityKey: adapter.exclusivityKey(for: slot, revoking: credential), isShared: isShared,
            isUnconfirmed: credential.isUnconfirmed, plan: plan, deadline: policy.deadline(reason))
        var duplicate: Retirement?
        apply(engine.handle(.retire(id, request)), duplicate: &duplicate)
        if let duplicate {
            handles[id] = nil
            jobs[id] = nil
            return duplicate
        }
        return handle
    }

    // MARK: - 執行引擎的決策

    private func send(_ event: TokenRetirementEngine.Event) {
        var ignored: Retirement?
        apply(engine.handle(event), duplicate: &ignored)
    }

    private func apply(_ decisions: [TokenRetirementEngine.Decision], duplicate: inout Retirement?) {
        for decision in decisions {
            switch decision {
            case .start(let id, let deadline): start(id, deadline: deadline)
            case .cancel(let id): executor.cancel(id)
            case .settled(let id, let outcome): settle(id, outcome)
            case .releaseLease(let key): wake(key)
            case .duplicate(let existing): duplicate = handles[existing]?.0
            }
        }
    }

    private func start(_ id: TokenRetirementEngine.ID, deadline: Duration) {
        guard let job = jobs[id] else { return }
        sinks[id] = job.sink
        // 強參考:執行器在期限內一定會回報一次,這一筆的結果才一定會結算(`Retirement.outcome` 不會懸著);
        // 回報完閉包就被丟掉,不會讓模組永遠不釋放。
        executor.start(id, work: job.work, sink: job.sink, deadline: deadline) { finish in
            switch finish {
            case .succeeded: self.send(.attemptSucceeded(id))
            case .failed(let code): self.send(.attemptFailed(id, code: code))
            case .deadline: self.send(.deadlineReached(id))
            }
        }
    }

    private func settle(_ id: TokenRetirementEngine.ID, _ outcome: RetirementOutcome) {
        jobs[id] = nil
        let report = sinks.removeValue(forKey: id)?.deviceKeyLeftBehind
        guard let (handle, reason) = handles[id] else { return }
        handles[id] = nil
        if case .orphaned = outcome {
            if reason == .hostRemoved { orphans.recordRemovedHost() } else { orphans.record(host: handle.slot.host) }
        }
        handle.settle(outcome, deviceKeyLeftBehind: report)
    }
}

extension ConnectionCredentials {
    /// 建立**唯一**的憑證模組(#1383、ADR-0036),並把它的撥號閘門換進主機服務存取。
    /// 這是 `ConnectionCredentials` 唯一的建立處(`CredentialLifecycleGuardTests` 守門):composition root 呼叫一次,
    /// 之後以 initializer 傳給 `HostsModel`、各畫面 model;沒有換實例、先建後設或回呼 `HostsModel` 的路徑。
    @MainActor
    public static func assemble(
        environment: RevocationEnvironment, sleep: @escaping Sleep = Sleeping.task
    ) -> HostConnectionDependencies {
        let credentials = ConnectionCredentials(
            store: environment.hostService.tokens, adapters: .standard(environment: environment), executor: TaskRetirementExecutor(sleep: sleep),
            policy: .standard)
        return HostConnectionDependencies(
            credentials: credentials, hostService: environment.hostService.gated(by: credentials),
            hostCredentials: environment.credentials, makeChannel: environment.makeChannel)
    }

    /// 測試用:指定 adapter 與執行器(測試在建構時給,不換實例)。
    @MainActor
    package static func assemble(
        store: any DeviceTokenStore, adapters: CredentialAdapters, executor: any RetirementExecuting, policy: RetirementPolicy = .standard
    ) -> ConnectionCredentials {
        ConnectionCredentials(store: store, adapters: adapters, executor: executor, policy: policy)
    }
}
