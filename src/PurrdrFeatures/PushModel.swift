import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent

/// 通知權限(只讀現況時不跳系統對話框)。「暫時授權」視為已授權(行為規格 F14)。
public enum PushAuthorization: Sendable, Equatable {
    case notDetermined
    case denied
    case authorized
}

/// 通知權限與 APNs device token(Seam 3:正式是 `SystemPushPlatform`,測試用假的)。
@MainActor
public protocol PushPlatform: AnyObject {
    /// 目前的權限;不會跳系統對話框。
    func authorization() async -> PushAuthorization
    /// 請求權限(會跳系統對話框)。只在使用者打開推播開關時呼叫。
    func requestAuthorization() async -> Bool
    /// 向 APNs 註冊並取得 device token。
    func deviceToken() async throws -> Data
    /// 打開 iOS 設定裡這個 app 的頁面(權限被拒時)。
    func openSettings()
}

/// 這支裝置的推播配對紀錄：每台主機的配對密鑰**雜湊**(不存密鑰)與每組配對上次以哪個 device token 註冊。
@MainActor
public protocol PushPairingStore: AnyObject {
    func keyHash(forHost host: String) -> String?
    func host(forKeyHash keyHash: String) -> String?
    /// 設成 `nil` 時一併清掉那組配對的註冊紀錄。
    func setKeyHash(_ keyHash: String?, forHost host: String)
    /// 所有配對(主機 id → 雜湊)。
    var pairings: [String: String] { get }
    /// 帶裝置 id 向後台註冊成功的配對(雜湊 → 當時的 device token);舊版 app 註冊的配對不在裡面。
    var registeredTokens: [String: String] { get }
    func setRegisteredToken(_ token: String?, forKeyHash keyHash: String)
    /// 這組配對要收的推播種類;沒記過(舊版 app 開的)是 `nil`。
    func kinds(forKeyHash keyHash: String) -> Set<PushKind>?
    func setKinds(_ kinds: Set<PushKind>?, forKeyHash keyHash: String)
    /// 這組配對有沒有開「通知帶內容」(#961);沒記過是關(預設)。後台為準,啟動與進通知畫面時以後台的值寫回。
    func includePreview(forKeyHash keyHash: String) -> Bool
    func setIncludePreview(_ includePreview: Bool, forKeyHash keyHash: String)
    /// 清除某個會員的分區(登出、刪除會員或換會員時,#405)。
    func removePartition(of memberID: String)
    /// 清除所有會員的分區(登入已失效或冷啟動時沒有會員)。
    func removeAllPartitions()
    /// 合併後留下的是另一個會員(#410):把舊會員分區的紀錄搬到新會員,舊的不留(後台的配對已跟著歸新會員)。
    func movePartition(from oldID: String, to newID: String)
    /// 配對有增減或分區被清除後呼叫(主機名稱對應表跟著更新,#431);`PushService` 建立時接上。
    var onPairingsChanged: (@MainActor () -> Void)? { get set }
}

extension PushPairingStore {
    public func host(forKeyHash keyHash: String) -> String? {
        pairings.first { $0.value == keyHash }?.key
    }

    public func keyHash(forHost host: String) -> String? { pairings[host] }
}

extension Set {
    /// 依 `isMember` 加入或移除(兩個配對存放處共用)。
    mutating func set(_ element: Element, isMember: Bool) {
        if isMember { insert(element) } else { remove(element) }
    }
}

/// 只在記憶體的紀錄(測試、UI 測試)。依會員分區(#405):沒有會員時讀到空的、寫入不留下。
@MainActor
public final class InMemoryPushPairingStore: PushPairingStore {
    private struct Records {
        var pairings: [String: String] = [:]
        var registeredTokens: [String: String] = [:]
        var kinds: [String: Set<PushKind>] = [:]
        var previews: Set<String> = []
    }

    private let partition: MemberPartition
    private var partitions: [String: Records] = [:]
    public var onPairingsChanged: (@MainActor () -> Void)?

    /// - Parameter partition: 目前的會員分區;預設固定一個會員(不必先登入)。
    public init(partition: MemberPartition = .fixed()) {
        self.partition = partition
    }

    private func update(_ change: (inout Records) -> Void) {
        guard let id = partition.memberID else { return }
        change(&partitions[id, default: Records()])
    }

    public var pairings: [String: String] { partition.memberID.flatMap { partitions[$0] }?.pairings ?? [:] }
    public var registeredTokens: [String: String] { partition.memberID.flatMap { partitions[$0] }?.registeredTokens ?? [:] }

    public func setKeyHash(_ keyHash: String?, forHost host: String) {
        update { records in
            if keyHash == nil, let old = records.pairings[host] {
                records.registeredTokens[old] = nil
                records.kinds[old] = nil
                records.previews.remove(old)
            }
            records.pairings[host] = keyHash
        }
        onPairingsChanged?()
    }

    public func setRegisteredToken(_ token: String?, forKeyHash keyHash: String) {
        update { $0.registeredTokens[keyHash] = token }
    }

    public func kinds(forKeyHash keyHash: String) -> Set<PushKind>? {
        partition.memberID.flatMap { partitions[$0] }?.kinds[keyHash]
    }

    public func setKinds(_ kinds: Set<PushKind>?, forKeyHash keyHash: String) {
        update { $0.kinds[keyHash] = kinds }
    }

    public func includePreview(forKeyHash keyHash: String) -> Bool {
        partition.memberID.flatMap { partitions[$0] }?.previews.contains(keyHash) ?? false
    }

    public func setIncludePreview(_ includePreview: Bool, forKeyHash keyHash: String) {
        update { $0.previews.set(keyHash, isMember: includePreview) }
        onPairingsChanged?()
    }

    public func removePartition(of memberID: String) {
        partitions[memberID] = nil
        onPairingsChanged?()
    }

    public func removeAllPartitions() {
        partitions = [:]
        onPairingsChanged?()
    }

    public func movePartition(from oldID: String, to newID: String) {
        guard oldID != newID else { return }
        partitions[newID] = partitions.removeValue(forKey: oldID)
        onPairingsChanged?()
    }
}

/// 存在 `UserDefaults` 的紀錄(只在這支裝置，不同步;雜湊不是祕密)。依會員分區(#405):key 帶會員 ID,
/// 沒有會員時讀到空的、寫入不留下。
@MainActor
public final class UserDefaultsPushPairingStore: PushPairingStore {
    private let defaults: UserDefaults
    private let partition: MemberPartition
    public var onPairingsChanged: (@MainActor () -> Void)?
    /// 舊版(沒有分區)的 key:`MemberLocalState.removeLegacyGlobalState` 升級時清掉。
    static let pairingsKey = "push.pairings"
    static let registeredTokensKey = "push.registeredTokens"
    static let kindsKey = "push.kinds"
    static let previewsKey = "push.includePreview"
    /// 依會員分區存放的所有 key(清除、搬移分區時逐一處理)。
    static let allKeys = [pairingsKey, registeredTokensKey, kindsKey, previewsKey]

    public init(defaults: UserDefaults = .standard, partition: MemberPartition) {
        self.defaults = defaults
        self.partition = partition
    }

    private func read<Value>(_ base: String, as type: Value.Type = Value.self) -> Value? {
        partition.key(base).flatMap { defaults.object(forKey: $0) as? Value }
    }

    private func write(_ value: Any, _ base: String) {
        guard let key = partition.key(base) else { return }
        defaults.set(value, forKey: key)
    }

    public var pairings: [String: String] {
        read(Self.pairingsKey) ?? [:]
    }

    public func setKeyHash(_ keyHash: String?, forHost host: String) {
        guard partition.memberID != nil else { return }
        var pairings = pairings
        if keyHash == nil, let old = pairings[host] {
            setRegisteredToken(nil, forKeyHash: old)
            setKinds(nil, forKeyHash: old)
            setIncludePreview(false, forKeyHash: old)
        }
        pairings[host] = keyHash
        write(pairings, Self.pairingsKey)
        onPairingsChanged?()
    }

    public var registeredTokens: [String: String] {
        read(Self.registeredTokensKey) ?? [:]
    }

    public func setRegisteredToken(_ token: String?, forKeyHash keyHash: String) {
        var tokens = registeredTokens
        tokens[keyHash] = token
        write(tokens, Self.registeredTokensKey)
    }

    /// 存成「雜湊 → 種類原始值陣列」;不認得的值略過。
    public func kinds(forKeyHash keyHash: String) -> Set<PushKind>? {
        guard let stored = read(Self.kindsKey, as: [String: [String]].self)?[keyHash] else { return nil }
        return Set(stored.map { PushKind($0) })
    }

    public func setKinds(_ kinds: Set<PushKind>?, forKeyHash keyHash: String) {
        var stored = read(Self.kindsKey, as: [String: [String]].self) ?? [:]
        stored[keyHash] = kinds.map(PushKind.wireValues)
        write(stored, Self.kindsKey)
    }

    /// 存成「開著的配對雜湊」陣列。
    public func includePreview(forKeyHash keyHash: String) -> Bool {
        read(Self.previewsKey, as: [String].self)?.contains(keyHash) ?? false
    }

    public func setIncludePreview(_ includePreview: Bool, forKeyHash keyHash: String) {
        var stored = Set(read(Self.previewsKey, as: [String].self) ?? [])
        stored.set(keyHash, isMember: includePreview)
        write(stored.sorted(), Self.previewsKey)
        onPairingsChanged?()
    }

    public func removePartition(of memberID: String) {
        for base in Self.allKeys {
            defaults.removeObject(forKey: "\(base).\(memberID)")
        }
        onPairingsChanged?()
    }

    public func removeAllPartitions() {
        for key in defaults.dictionaryRepresentation().keys {
            for base in Self.allKeys where key.hasPrefix("\(base).") {
                defaults.removeObject(forKey: key)
            }
        }
        onPairingsChanged?()
    }

    public func movePartition(from oldID: String, to newID: String) {
        guard oldID != newID else { return }
        for base in Self.allKeys {
            defaults.set(defaults.object(forKey: "\(base).\(oldID)"), forKey: "\(base).\(newID)")
            defaults.removeObject(forKey: "\(base).\(oldID)")
        }
        onPairingsChanged?()
    }
}

/// 推播的設定(composition root 提供)。
public struct PushConfiguration: Sendable {
    /// 主機外掛呼叫的後台網址(`<後台>/v1/push`),寫進主機上的配對檔。
    public var endpoint: URL
    public var environment: MemberSession.PushEnvironment
    /// `herdr plugin install` 的來源(公開 repo `owner/repo`)。
    public var pluginSource: String

    public init(endpoint: URL, environment: MemberSession.PushEnvironment, pluginSource: String) {
        self.endpoint = endpoint
        self.environment = environment
        self.pluginSource = pluginSource
    }
}

/// 「傳送測試通知」(#328):請後端或主機對這支裝置送一則測試通知。
/// 正式 app 一律經主機服務的 `push.test`(SSH 主機經橋接,#783);
/// `PushService.testNotifications` 是全域的替身(UI 測試),優先於各主機自己的送出管道(`PushModel.testSender`)。
public protocol PushTestNotificationSending: Sendable {
    func sendTest(hostID: String) async throws
}

/// 推播的共用部分：後台、權限與 token、配對紀錄、這支裝置。每台主機的開關是 `PushModel`。
@MainActor
public final class PushService {
    let session: MemberSession
    let platform: any PushPlatform
    public let store: any PushPairingStore
    let configuration: PushConfiguration
    let isSignedIn: @MainActor () async -> Bool
    private let loadDevice: @MainActor () throws -> PushDeviceIdentity
    private var loadedDevice: PushDeviceIdentity?
    private var models: [WeakPushModel] = []
    /// 傳送測試通知的管道;`nil` 時不提供這個功能。
    public var testNotifications: (any PushTestNotificationSending)?
    /// 主機名稱對應表的共用儲存(App Group,#431);`nil` 時不寫。
    private let hostNameSharing: (any PushHostNameSharing)?
    /// 撤銷失敗待重送的配對(#691;正式實作存 Keychain)。
    let pendingRevocations: any PendingPushRevocations
    private var latestHostNames: [String: String] = [:]
    /// 主機 id → 這次執行讀到的來源 id → 名稱(#1604);沒讀到的主機沿用上次寫的。
    private var latestSourceNames: [String: [String: String]] = [:]
    /// 通知設定(#705):後台的種類清單與配對。
    public private(set) lazy var settings = PushSettingsModel(service: self)

    /// - Parameters:
    ///   - loadDevice: 這支裝置(Keychain 的推播 id、預設名稱與型號);讀不到(還沒第一次解鎖)時丟錯，之後用到時再試。
    ///   - isSignedIn: 現在有沒有登入會員(#675:推播只要求登入，不要求 Purrdr Plus)。
    public init(
        session: MemberSession, platform: any PushPlatform, store: any PushPairingStore,
        loadDevice: @escaping @MainActor () throws -> PushDeviceIdentity,
        configuration: PushConfiguration, hostNames hostNameSharing: (any PushHostNameSharing)? = nil,
        pendingRevocations: any PendingPushRevocations = InMemoryPendingPushRevocations(),
        isSignedIn: @escaping @MainActor () async -> Bool
    ) {
        self.pendingRevocations = pendingRevocations
        self.session = session
        self.platform = platform
        self.store = store
        self.loadDevice = loadDevice
        self.configuration = configuration
        self.hostNameSharing = hostNameSharing
        self.isSignedIn = isSignedIn
        store.onPairingsChanged = { [weak self] in self?.publishHostNames() }
    }

    /// 主機名稱(主機 id → 顯示名稱)有變時由 `HostsModel` 呼叫(#431);連同目前的配對寫成「配對雜湊 → 名稱」。
    public func updateHostNames(_ names: [String: String]) {
        latestHostNames = names
        publishHostNames()
    }

    /// 某台主機回報的來源(id → 顯示名稱)有變時由 `HostsModel` 呼叫;空的代表沒有來源了。
    public func updateSourceNames(_ names: [String: String], forHost hostID: String) {
        guard latestSourceNames[hostID] != names else { return }
        latestSourceNames[hostID] = names
        publishHostNames()
    }

    // MARK: - 主機名稱與圖示同步到後台(ADR-0016、#706)

    /// 主機 id → 這台主機現在的名稱與圖示(`HostsModel` 在主機清單或圖示變動時更新)。
    /// **主機名稱與圖示屬個人資料:不寫進診斷檔或 log**,這裡所有失敗都不記內容(只吞掉等下次補)。
    private var hostProfiles: [String: PushHostProfile] = [:]
    /// 配對雜湊 → 後台目前記的名稱與圖示(啟動讀配對清單得到;補傳成功後更新)。沒有紀錄的視為不知道,會補傳。
    private var backendProfiles: [String: PushHostProfile] = [:]
    private var reconcileRunning = false
    /// 一輪進行中又被要求的範圍(併成最寬的一個):這輪做完接著再跑一輪。
    private var reconcileQueued: ReconcileScope?
    /// 一輪進行中才呼叫的人:等到接著的那輪也做完才返回(呼叫端要的是「已對帳」,不是「已排隊」)。
    private var reconcileWaiters: [CheckedContinuation<Void, Never>] = []
    /// 即時動態的活動權杖(hex,#763):`Activity.pushTokenUpdates` 給的;沒有活動是 `nil`。
    private var activityToken: String?
    /// 後台已記下的活動權杖(註冊成功才記)。
    private var registeredActivityToken: String?
    /// 使用者選的即時動態清單(ADR-0032、#1228):由追蹤器依聊天選擇算出,只含有推播配對的主機;`nil` 是還沒給、舊後台不支援或登出。
    private var activityList: [PushActivityListItem]?
    /// 後台已記下的清單(送成功才記;重新啟動後不知道,所以每次啟動第一輪一定重送,聊天在關閉期間消失的也一併補上)。
    private var registeredActivityList: [PushActivityListItem]?
    /// 後台是否有即時動態清單介面:`false`(舊後台)時 app 退回自動挑選;不知道(還沒送過)視為有。只在本次執行內記。
    public private(set) var supportsActivityList: Bool?
    /// 後台支援與否改變時通知(舊後台 → 退回自動挑選)。
    public var onActivityListSupportChange: (@MainActor (Bool) -> Void)?

    /// 即時動態的選擇有變(或回到前景重新算出來)時呼叫:整份清單送給後台,和配對同一輪對帳。同一份清單不重送;不支援的後台不送。
    /// - Returns: 對帳的 task(沒有要送時是 `nil`);呼叫端不必等它,測試用來對齊。
    @discardableResult
    public func setActivityList(_ items: [PushActivityListItem]?) -> Task<Void, Never>? {
        guard supportsActivityList != false, items != activityList else { return nil }
        activityList = items
        guard items != nil else { return nil }
        return Task { await reconcile(scope: .activityTokenOnly) }
    }

    /// 即時動態的活動權杖有變(拿到新的、活動結束)時呼叫:和配對同一輪對帳送給後台。登入前或離線時下一輪自然補上。
    public func setActivityToken(_ token: String?) {
        guard token != activityToken else { return }
        activityToken = token
        Task { await reconcile() }
    }

    /// 登出前呼叫:盡力移除後台的活動權杖(失敗不擋登出;後台會跟著工作階段與配對清理)。
    /// 經對帳的單一進行輪送出:進行中的那輪(可能正在註冊這個權杖)做完才移除,另一輪也不會重送移除。
    public func removeActivityToken() async {
        activityToken = nil
        activityList = nil
        registeredActivityList = nil
        await reconcile(scope: .activityTokenOnly)
    }
    /// 啟動的補傳做過了:之後的改名與換圖示才即時同步(之前的由啟動一併處理,免得每次都重送一遍)。
    private var profilesReconciled = false

    /// 主機的名稱或圖示有變時呼叫。已啟動補傳過就立刻同步到後台;失敗不擋使用者,下次啟動或網路恢復再補。
    /// - Returns: 同步的 task(還不需要同步時是 `nil`);呼叫端不必等它,測試用來對齊。
    @discardableResult
    public func updateHostProfiles(_ profiles: [String: PushHostProfile]) -> Task<Void, Never>? {
        hostProfiles = profiles
        guard profilesReconciled, !store.pairings.isEmpty else { return nil }
        return Task { await reconcile() }
    }

    /// 新配對註冊時帶的名稱與圖示;都沒有時回 `nil`。
    func profile(forHost hostID: String) -> PushHostProfile? {
        hostProfiles[hostID].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// 後台已記下這組配對的名稱與圖示(註冊成功時)。
    func noteBackendProfile(_ profile: PushHostProfile?, forKeyHash keyHash: String) {
        backendProfiles[keyHash] = profile ?? PushHostProfile(name: nil, icon: nil)
    }

    /// 讀到後台的配對清單:記下後台已有的名稱與圖示,補傳只送不一樣的。
    func noteBackendPairings(_ records: [PushPairingRecord]) {
        for record in records {
            backendProfiles[record.keyHash] = PushHostProfile(name: record.name, icon: record.icon)
        }
    }

    /// 第一個 frame 之後才寫對應表(#590);沒設閘就立刻寫。
    public var launchGate: LaunchGate?
    private var hostNamesPublishDeferred = false

    private func publishHostNames() {
        guard hostNameSharing != nil else { return }
        if let launchGate, !launchGate.isOpen {
            guard !hostNamesPublishDeferred else { return }
            hostNamesPublishDeferred = true
            launchGate.run { [weak self] in
                Task { @MainActor in
                    self?.hostNamesPublishDeferred = false
                    self?.writeHostNames()
                }
            }
            return
        }
        writeHostNames()
    }

    private func writeHostNames() {
        guard let hostNameSharing else { return }
        let pairings = store.pairings
        hostNameSharing.save(PushHostNameMap.make(pairings: pairings, hostNames: latestHostNames))
        var sources = hostNameSharing.loadSources().filter { pairings.values.contains($0.key) }
        for (host, names) in latestSourceNames {
            if let keyHash = pairings[host] { sources[keyHash] = names.isEmpty ? nil : names }
        }
        hostNameSharing.saveSources(sources)
    }

    /// 這支裝置已知時(測試、UI 測試)。
    public convenience init(
        session: MemberSession, platform: any PushPlatform, store: any PushPairingStore, device: PushDeviceIdentity,
        configuration: PushConfiguration, hostNames hostNameSharing: (any PushHostNameSharing)? = nil,
        pendingRevocations: any PendingPushRevocations = InMemoryPendingPushRevocations(),
        isSignedIn: @escaping @MainActor () async -> Bool
    ) {
        self.init(
            session: session, platform: platform, store: store, loadDevice: { device }, configuration: configuration,
            hostNames: hostNameSharing, pendingRevocations: pendingRevocations, isSignedIn: isSignedIn)
    }

    /// 這支裝置;第一次成功讀到後記住。
    public func device() throws -> PushDeviceIdentity {
        if let loadedDevice { return loadedDevice }
        let device = try loadDevice()
        loadedDevice = device
        return device
    }

    /// 啟動時：先判斷這支裝置是否已被遠端關閉，判斷得了才補註冊(避免把被撤銷的配對註冊回來)。
    public func refreshAtLaunch() async {
        guard await reconcileRemoteRevocation() else {
            await reconcile(scope: .revocationsOnly)
            return
        }
        await reconcile(scope: .withoutNames)
        await settings.load()
        // 升級後第一次啟動與之前沒補成的改名:讀到後台的名稱後,只補後台沒有或不一樣的。
        profilesReconciled = true
        await reconcile()
    }

    /// 通知設定的種類或配對有變(讀到後台的配對):各主機的開關重讀本機紀錄。
    func kindsChanged() {
        models.removeAll { $0.model == nil }
        for entry in models {
            entry.model?.reloadKinds()
        }
    }

    /// 撤銷後台配對;失敗(連不上、後台錯誤)就記進待撤銷清單等重送。登入已失效沒有權杖可撤銷,後台依會員的工作階段處理,不記。
    func revoke(keyHash: String) async {
        do {
            try await session.revokePushPairing(keyHash: keyHash)
        } catch BackendError.signedOut {
            return
        } catch {
            pendingRevocations.add(keyHash)
        }
    }

    /// 一輪對帳的範圍。
    enum ReconcileScope {
        case everything
        /// 還沒讀到後台記的名稱(啟動第一輪):註冊照做,不補名。
        case withoutNames
        /// 還判斷不了這支裝置有沒有被遠端關閉:只撤銷。
        case revocationsOnly
        /// 登出前:只處理即時動態的活動權杖。
        case activityTokenOnly

        /// 範圍由窄到寬:併成一輪時取寬的。
        private var breadth: Int {
            switch self {
            case .activityTokenOnly: 0
            case .revocationsOnly: 1
            case .withoutNames: 2
            case .everything: 3
            }
        }

        func merged(with other: ReconcileScope?) -> ReconcileScope {
            guard let other, other.breadth > breadth else { return self }
            return other
        }
    }

    /// 一輪對帳(#760):待撤銷、註冊(權杖輪替、舊版 app)與補名一起算成請求送出。失敗的下一輪自然補上
    /// (啟動、網路恢復、改名時呼叫);同時只跑一輪,期間的要求併成再跑一輪;登入失效就停。
    public func reconcile() async {
        await reconcile(scope: .everything)
    }

    func reconcile(scope: ReconcileScope) async {
        guard !reconcileRunning else {
            reconcileQueued = scope.merged(with: reconcileQueued)
            await withCheckedContinuation { reconcileWaiters.append($0) }
            return
        }
        reconcileRunning = true
        defer {
            reconcileRunning = false
            reconcileQueued = nil
            let waiters = reconcileWaiters
            reconcileWaiters = []
            for waiter in waiters { waiter.resume() }
        }
        var scope = scope
        while true {
            guard await runReconcileRound(scope: scope) else { return }
            guard let queued = reconcileQueued else { return }
            reconcileQueued = nil
            scope = queued
        }
    }

    /// - Returns: `false` 表示登入已失效。
    private func runReconcileRound(scope: ReconcileScope) async -> Bool {
        if scope == .activityTokenOnly {
            let result = await PushReconciler.run(
                desired: PushDesiredState(deviceToken: nil, activityToken: activityToken, activityList: activityList),
                observed: PushObservedState(registeredActivityToken: registeredActivityToken, registeredActivityList: registeredActivityList)
            ) { request in
                try await self.send(request)
            }
            return !result.signedOut
        }
        let pairings = store.pairings.sorted { $0.value < $1.value }.map {
            PushDesiredPairing(keyHash: $0.value, kinds: store.kinds(forKeyHash: $0.value), profile: profile(forHost: $0.key))
        }
        var deviceTokenHex: String?
        if scope != .revocationsOnly, !pairings.isEmpty, (try? device()) != nil, await platform.authorization() == .authorized,
           let token = try? await platform.deviceToken() {
            deviceTokenHex = Self.hex(token)
        }
        var knownProfiles = backendProfiles
        if scope == .withoutNames {
            for pairing in pairings {
                knownProfiles[pairing.keyHash] = pairing.profile
            }
        }
        let desired = PushDesiredState(
            deviceToken: deviceTokenHex, pairings: pairings, revocations: pendingRevocations.keyHashes, activityToken: activityToken,
            activityList: activityList)
        let observed = PushObservedState(
            registeredTokens: store.registeredTokens, backendProfiles: knownProfiles, registeredActivityToken: registeredActivityToken,
            registeredActivityList: registeredActivityList)
        let result = await PushReconciler.run(desired: desired, observed: observed) { request in
            try await self.send(request)
        }
        return !result.signedOut
    }

    /// 後台對清單回 404 時,這兩個是「介面在、但裝置或配對不存在」(可重試),其餘的 404 才是舊後台沒有這個介面。
    static let knownListNotFoundCodes: Set<String> = ["device_not_found", "pairing_not_found"]

    private func noteActivityListSupport(_ supported: Bool) {
        guard supportsActivityList != supported else { return }
        supportsActivityList = supported
        onActivityListSupportChange?(supported)
    }

    /// 送出一個請求,成功才記下結果。
    private func send(_ request: PushRequest) async throws {
        switch request {
        case .register(let keyHash, let deviceToken, let kinds, let profile):
            let identity = try device()
            try await session.registerPushPairing(
                keyHash: keyHash, deviceToken: deviceToken, environment: configuration.environment, device: identity,
                kinds: kinds, profile: profile)
            store.setRegisteredToken(deviceToken, forKeyHash: keyHash)
            if let profile { noteBackendProfile(profile, forKeyHash: keyHash) }
        case .updateProfile(let keyHash, let profile):
            try await session.updatePushPairing(keyHash: keyHash, profile: profile)
            backendProfiles[keyHash] = profile
        case .revoke(let keyHash):
            try await session.revokePushPairing(keyHash: keyHash)
            pendingRevocations.remove(keyHash)
        case .registerActivityToken(let token):
            let identity = try device()
            try await session.registerLiveActivityToken(deviceID: identity.id, token: token, environment: configuration.environment)
            registeredActivityToken = token
        case .removeActivityToken:
            let identity = try device()
            try await session.removeLiveActivityToken(deviceID: identity.id)
            registeredActivityToken = nil
            // 後台移除權杖時連這支裝置的清單一起清掉,回到自動挑選:下一輪要補送。
            registeredActivityList = nil
        case .setActivityList(let items):
            let identity = try device()
            do {
                try await session.setLiveActivityList(deviceID: identity.id, items: items)
                registeredActivityList = items
                noteActivityListSupport(true)
            } catch BackendError.backend(let status, let code, _) where status == 404 && !Self.knownListNotFoundCodes.contains(code) {
                // 舊後台沒有這個介面:不報錯給使用者,app 退回自動挑選,本次執行不再嘗試。
                registeredActivityList = items
                noteActivityListSupport(false)
            }
        }
    }

    /// 這支裝置已不在後台的「通知裝置」(被別支裝置關閉)就清掉帶裝置 id 註冊過的配對，「通知」區塊回到關閉。
    /// 判斷得了(或不需要判斷)回 `true`;讀不到清單或這支裝置的 id 時回 `false`。
    @discardableResult
    public func reconcileRemoteRevocation() async -> Bool {
        guard store.pairings.values.contains(where: { store.registeredTokens[$0] != nil }) else { return true }
        guard let device = try? device(),
              let devices = try? await session.pushDevices(currentDeviceID: device.id.backendValue) else { return false }
        reconcile(with: devices)
        return true
    }

    /// 清單裡沒有這支裝置時，清掉帶裝置 id 註冊過的配對(舊版 app 註冊的不在清單裡，留著等補註冊)。
    func reconcile(with devices: [PushDevice]) {
        guard let device = try? device(),
              !devices.contains(where: { $0.isCurrent || $0.id == device.id.backendValue }) else { return }
        let revoked = store.pairings.filter { store.registeredTokens[$0.value] != nil }.keys
        guard !revoked.isEmpty else { return }
        forget(hosts: Array(revoked))
    }

    /// 這支裝置的後台配對已全部撤銷：清掉本機紀錄，主機上的殘留配對由外掛收到 410 時清掉。
    func forgetAllPairings() {
        forget(hosts: Array(store.pairings.keys))
    }

    private func forget(hosts: [String]) {
        for host in hosts {
            store.setKeyHash(nil, forHost: host)
        }
        models.removeAll { $0.model == nil }
        for entry in models {
            entry.model?.pairingRevoked()
        }
    }

    /// 會員分區換了(登入、登出、換會員)或被清除後:各主機的開關重讀本機紀錄。
    public func reloadModels() {
        publishHostNames()
        // 換會員或登出:後台的紀錄不再適用,下次啟動流程重新讀。
        backendProfiles = [:]
        profilesReconciled = false
        models.removeAll { $0.model == nil }
        for entry in models {
            entry.model?.reloadFromStore()
        }
    }

    func track(_ model: PushModel) {
        models.removeAll { $0.model == nil }
        models.append(WeakPushModel(model: model))
    }

    /// `forget` 刪完配對後不做任何事(預設值用常數，見 `AsyncDefaultArgumentTests`)。
    nonisolated public static let nothingAfterRemoving: @Sendable () async -> Void = {}

    /// 移除主機時：不等待地刪掉那台主機上的配對並撤銷(行為規格 F14)。刪完配對後呼叫 `afterRemoving`(例如關閉為此另開的連線)。
    /// `installer` 是 `nil`(連不上主機服務)時只撤銷後台配對。
    /// 回傳的 task 在配對刪完、後台撤銷後結束(呼叫端要排在它之後做事時等它)。
    @discardableResult
    public func forget(
        hostID: String, installer: (any PushPluginInstalling)?,
        afterRemoving: @escaping @Sendable () async -> Void = PushService.nothingAfterRemoving
    ) -> Task<Void, Never>? {
        guard let keyHash = store.keyHash(forHost: hostID) else { return nil }
        store.setKeyHash(nil, forHost: hostID)
        return finishForgetting(keyHash: keyHash, installer: installer, afterRemoving: afterRemoving)
    }

    /// 只清這支裝置本機的配對紀錄(刪除主機時由 `HostsModel` 的本機清除處呼叫,不看撤銷工作有沒有執行);
    /// 已清過就什麼都不做。主機端的移除與後台撤銷由 `finishForgetting` 做。
    public func forgetLocalRecord(hostID: String) {
        guard store.keyHash(forHost: hostID) != nil else { return }
        store.setKeyHash(nil, forHost: hostID)
    }

    /// 排程撤銷工作時記下的配對雜湊(本機紀錄之後可能已被清掉,所以工作拿它、不再讀本機紀錄)。
    public func pairingKeyHash(forHost hostID: String) -> String? { store.keyHash(forHost: hostID) }

    /// 主機端移除配對(經 `installer`)並撤銷後台配對;不碰本機紀錄。
    @discardableResult
    public func finishForgetting(
        keyHash: String, installer: (any PushPluginInstalling)?,
        afterRemoving: @escaping @Sendable () async -> Void = PushService.nothingAfterRemoving
    ) -> Task<Void, Never> {
        Task {
            try? await installer?.remove()
            await afterRemoving()
            await revoke(keyHash: keyHash)
        }
    }

    /// 這支裝置在某台主機的推播外掛安裝：每次操作才讀裝置 id(Keychain 可能還沒解鎖),讀不到丟 `PushDeviceIDError`。
    public func installer(_ make: @escaping @Sendable (PushDeviceID) -> any PushPluginInstalling) -> any PushPluginInstalling {
        DeviceBoundPushPluginInstaller(deviceID: { [weak self] in
            guard let self else { throw CancellationError() }
            return try self.device().id
        }, make: make)
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}

/// 操作時才取得裝置 id 的推播外掛安裝。
private struct DeviceBoundPushPluginInstaller: PushPluginInstalling {
    let deviceID: @MainActor @Sendable () throws -> PushDeviceID
    let make: @Sendable (PushDeviceID) -> any PushPluginInstalling

    private func resolved() async throws -> any PushPluginInstalling {
        let id = try await deviceID()
        return make(id)
    }

    func status() async throws -> PushPluginStatus { try await resolved().status() }
    func install(_ pairing: PushPairingFile) async throws { try await resolved().install(pairing) }
    func remove() async throws { try await resolved().remove() }
    func updateMuted(_ muted: Set<String>, includePreview: Bool?, notifyShellDone: Bool?) async throws {
        try await resolved().updateMuted(muted, includePreview: includePreview, notifyShellDone: notifyShellDone)
    }
    func updatePluginIfNeeded() async throws -> Bool { try await resolved().updatePluginIfNeeded() }
}

@MainActor
private final class WeakPushModel {
    weak var model: PushModel?

    init(model: PushModel) {
        self.model = model
    }
}

/// 一台主機的推播開關(行為規格 F14、ADR-0004)。
///
/// 打開：Purrdr Plus → 通知權限(只有這裡會跳系統對話框)→ APNs token → 檢查主機並請使用者確認(以哪個使用者安裝)
/// → 產生配對密鑰、向後台註冊雜湊 → 經推播外掛安裝寫配對並安裝主機外掛。主機失敗就撤銷剛註冊的配對。
/// 關閉：移除主機上這支裝置的配對(最後一支裝置時連外掛)→ 撤銷這支裝置的後台配對。
@MainActor
@Observable
public final class PushModel {
    public enum State: Equatable {
        case off
        case checking
        /// 等使用者確認：會以 `user` 在主機上安裝外掛(主機服務不回報使用者，是 `nil`)。
        case confirming(user: String?)
        case turningOn
        case on
        case turningOff
    }

    public enum Problem: Equatable {
        /// Demo 主機不能推播。
        case demoHost
        /// 還沒登入(或登入已失效):先登入會員。
        case needsSignIn
        /// 通知權限被拒：到 iOS 設定打開。
        case permissionDenied
        /// 取不到 APNs token(模擬器、缺 entitlement);附原始錯誤。
        case unsupportedDevice(DisplayedError)
        /// 主機服務太舊，不能代裝外掛：附依已安裝版本的更新指令。
        case hostServiceOutdated(HostServiceUpdateCommands)
        /// Keychain 讀不到這支裝置的推播 id(裝置還沒第一次解鎖);稍後再試。
        case deviceIDUnavailable(DisplayedError)
        /// 通知開著，但主機上的靜音清單沒改成;附原因。
        case mutedSyncFailed(DisplayedError)
        /// 通知開著，但要收的種類沒改成(維持原本的);附原因。
        case kindsUpdateFailed(DisplayedError)
        /// 「通知帶內容」沒改成;附原因。
        case previewUpdateFailed(DisplayedError)
        /// 「指令完成」推播沒改成;附原因。
        case shellDoneUpdateFailed(DisplayedError)
        case failed(DisplayedError)
    }

    public private(set) var state: State = .off
    public var problem: Problem?
    /// 這台主機上另外幾支裝置開著通知(上次查狀態的結果;不列出是哪些裝置)。
    public private(set) var otherDevices = 0
    /// 上次查狀態時主機外掛已裝(別的裝置或使用者裝的):開啟只新增這支裝置的配對。
    public private(set) var pluginAlreadyInstalled = false
    /// 這台主機要收的推播種類(開著時才有意義)。
    public private(set) var kinds: Set<PushKind> = PushModel.fallbackDefaultKinds
    /// 正在向後台改種類。
    public private(set) var isUpdatingKinds = false
    /// 「通知帶內容」(#961):通知會顯示 Agent 最後一則回覆的開頭。預設關;開著時才有意義(通知開著)。
    public private(set) var includePreview = false
    /// 主機服務認得「通知帶內容」(上次查狀態的結果);舊版主機服務是 `false`,畫面不顯示開關。
    public private(set) var supportsPreview = false
    /// 正在改「通知帶內容」。
    public private(set) var isUpdatingPreview = false
    /// 「指令完成」(purrdr.host#246):純 shell Pane 的指令跑完時推播。預設開;以主機上的值為準(查狀態時讀回),重新配對時帶出目前的值。
    public private(set) var notifyShellDone = true
    /// 主機服務認得「指令完成」開關(上次查狀態的結果);舊版主機服務是 `false`,畫面不顯示開關。
    public private(set) var supportsShellDone = false
    /// 正在改「指令完成」。
    public private(set) var isUpdatingShellDone = false

    /// 內建備援的預設種類(後台清單讀不到時,新開啟的主機收這些)。
    public static let fallbackDefaultKinds: Set<PushKind> = [.blocked, .done]
    /// 舊版 app 開的配對沒記種類：後台當成只收「需要你」。
    static let legacyKinds: Set<PushKind> = [.blocked]

    private let service: PushService?
    private let hostID: String?
    private let installer: (any PushPluginInstalling)?
    private let muted: @MainActor () -> Set<String>
    private var deviceToken: Data?

    /// - Parameters:
    ///   - service: `nil` 時這個 app 沒有推播(例如 UI 測試以外沒設定)。
    ///   - hostID: 主機 id;Demo 主機是 `nil`。
    ///   - installer: 這支裝置在這台主機的推播外掛安裝;`nil` 時這台主機沒有推播。
    ///   - muted: 目前靜音的聊天(session 值,存在本機的聊天偏好),配對時寫進主機。
    ///   - testSender: 這台主機自己的測試通知送出管道;`nil` 時沒有(`PushService.testNotifications` 有值時以它為準)。
    public init(service: PushService?, hostID: String?, installer: (any PushPluginInstalling)?,
                testSender: (any PushTestNotificationSending)? = nil,
                muted: @escaping @MainActor () -> Set<String>) {
        self.testSender = testSender
        self.service = service
        self.hostID = hostID
        self.installer = installer
        self.muted = muted
        if let hostID, let store = service?.store, let keyHash = store.keyHash(forHost: hostID) {
            state = .on
            kinds = store.kinds(forKeyHash: keyHash) ?? Self.legacyKinds
            includePreview = store.includePreview(forKeyHash: keyHash)
        }
        service?.track(self)
    }

    /// 會員分區換了:依目前會員的本機紀錄回到開著或關閉(進行中的開關動作不打斷)。
    func reloadFromStore() {
        guard let hostID, let store = service?.store else { return }
        switch state {
        case .off, .on:
            break
        default:
            return
        }
        problem = nil
        if let keyHash = store.keyHash(forHost: hostID) {
            state = .on
            kinds = store.kinds(forKeyHash: keyHash) ?? Self.legacyKinds
            includePreview = store.includePreview(forKeyHash: keyHash)
        } else {
            state = .off
            kinds = Self.fallbackDefaultKinds
            includePreview = false
        }
    }

    /// 讀到後台的配對後:開著的主機以本機紀錄(已被後台的值取代)為準更新種類。
    package func reloadKinds() {
        guard state == .on, let hostID, let store = service?.store, let keyHash = store.keyHash(forHost: hostID) else { return }
        if !isUpdatingPreview { includePreview = store.includePreview(forKeyHash: keyHash) }
        guard let stored = store.kinds(forKeyHash: keyHash) else { return }
        kinds = stored
    }

    /// 這支裝置被遠端關閉(配對已撤銷):回到關閉。
    func pairingRevoked() {
        guard state == .on, let hostID, service?.store.keyHash(forHost: hostID) == nil else { return }
        state = .off
    }

    public var isAvailable: Bool { service != nil && installer != nil }

    /// 測試通知的結果。
    public enum TestNotification: Equatable {
        case idle
        case sending
        case sent
        case failed(DisplayedError)
    }

    public private(set) var testNotification: TestNotification = .idle

    /// 這台主機自己的測試通知送出管道(SSH 主機由 `HostsModel` 接上);`PushService.testNotifications` 有值時以它為準。
    public let testSender: (any PushTestNotificationSending)?

    private var testNotificationSender: (any PushTestNotificationSending)? { service?.testNotifications ?? testSender }

    /// 測試通知失敗的底層原因記到這裡(#815;畫面訊息不變)。
    public var diagnosticEvents: DiagnosticEvents = .discarding

    /// 通知開著、而且有送出管道時才能送測試通知。
    public var canSendTestNotification: Bool {
        state == .on && hostID != nil && testNotificationSender != nil
    }

    /// 使用者看過結果提示(或重新開始)。
    public func dismissTestNotification() {
        if testNotification != .sending { testNotification = .idle }
    }

    /// 送測試通知;結果在 `testNotification`(失敗附原因)。
    public func sendTestNotification() async {
        guard canSendTestNotification, testNotification != .sending,
              let sender = testNotificationSender, let hostID else { return }
        testNotification = .sending
        let startedAt = ContinuousClock.now
        do {
            try await sender.sendTest(hostID: hostID)
            testNotification = .sent
        } catch PushTestNotificationError.notPaired {
            diagnosticEvents.record(PushTestFailureDiagnostic.event(for: PushTestNotificationError.notPaired, elapsed: ContinuousClock.now - startedAt))
            // 主機上已沒有有效配對(被刪、後台已撤銷):與改靜音遇到 notPaired 相同，這台回到未開啟並撤銷後台配對，使用者重新開啟。
            testNotification = .failed(DisplayedError(
                Self.describeTestFailure(PushTestNotificationError.notPaired), error: PushTestNotificationError.notPaired))
            if let service, let keyHash = service.store.keyHash(forHost: hostID) {
                service.store.setKeyHash(nil, forHost: hostID)
                Task { await service.revoke(keyHash: keyHash) }
            }
            state = .off
            problem = nil
        } catch {
            diagnosticEvents.record(PushTestFailureDiagnostic.event(for: error, elapsed: ContinuousClock.now - startedAt))
            testNotification = .failed(DisplayedError(Self.describeTestFailure(error), error: error))
        }
    }

    /// 使用者打開開關。
    public func requestOn() async {
        guard state == .off, let service, let installer else { return }
        problem = nil
        guard hostID != nil else {
            problem = .demoHost
            return
        }
        do { _ = try service.device() } catch { return stop(Self.deviceIDUnavailable(error)) }
        state = .checking
        guard await service.isSignedIn() else { return stop(.needsSignIn) }
        switch await service.platform.authorization() {
        case .authorized:
            break
        case .denied:
            return stop(.permissionDenied)
        case .notDetermined:
            guard await service.platform.requestAuthorization() else { return stop(.permissionDenied) }
        }
        do {
            deviceToken = try await service.platform.deviceToken()
        } catch {
            return stop(.unsupportedDevice(DisplayedError(error.localizedDescription, error: error)))
        }
        do {
            let status = try await installer.status()
            record(status)
            state = .confirming(user: status.user)
        } catch {
            stop(Self.problem(for: error))
        }
    }

    public func cancel() {
        if case .confirming = state { state = .off }
    }

    /// 重讀後台的種類清單與配對(進通知畫面時);讀不到時維持現有的(內建備援或上次讀到的)。
    public func refreshKindSettings() async {
        await service?.settings.load()
    }

    /// 這台主機的種類開關(後台的清單;讀不到時是內建的五種)。
    public func kindChoices(context: PushKindContext) -> [PushKindChoice] {
        service?.settings.choices(for: context) ?? PushKindCatalog.builtIn.definitions.map {
            // 內建文字已依系統語言(String Catalog);resolved 照後台文字的同一條路取用。
            let languages = Bundle.main.preferredLocalizations
            return PushKindChoice(
                kind: $0.kind, title: $0.name.resolved(preferredLanguages: languages), details: $0.description.resolved(preferredLanguages: languages),
                availability: $0.availability(installsViaHostService: context.installsViaHostService, hostServiceVersion: context.hostServiceVersion))
        }
    }

    /// 使用者確認安裝。`kindContext` 是這台主機的連線方式與版本,決定新配對預設收哪些種類。
    public func confirm(kindContext: PushKindContext = .ssh) async {
        guard case .confirming = state, let service, let installer, let hostID, let deviceToken else { return }
        let device: PushDeviceIdentity
        do { device = try service.device() } catch { return stop(Self.deviceIDUnavailable(error)) }
        state = .turningOn
        // 重裝或換 app 後主機上還留著舊配對、本機沒有紀錄:先撤銷後台的舊雜湊,新密鑰註冊後後台才不會有孤兒(#955)。
        // 查不到狀態或主機不回報雜湊就照舊,不擋開啟。
        if let stale = (try? await installer.status())?.keyHash, stale != service.store.keyHash(forHost: hostID) {
            await service.revoke(keyHash: stale)
        }
        let key = PushPairingKey.generate()
        let tokenHex = PushService.hex(deviceToken)
        let defaultKinds = service.settings.defaultKinds(for: kindContext)
        let profile = service.profile(forHost: hostID)
        do {
            try await service.session.registerPushPairing(
                keyHash: key.hash, deviceToken: tokenHex, environment: service.configuration.environment, device: device,
                kinds: defaultKinds, profile: profile)
            if let profile { service.noteBackendProfile(profile, forKeyHash: key.hash) }
        } catch BackendError.signedOut {
            return stop(.needsSignIn)
        } catch {
            return stop(.failed(DisplayedError(Self.describe(error), error: error)))
        }
        do {
            let file = PushPairingFile(endpoint: service.configuration.endpoint, key: key, muted: muted(), notifyShellDone: notifyShellDone)
            try await installer.install(file)
        } catch {
            await service.revoke(keyHash: key.hash)
            return stop(Self.problem(for: error))
        }
        service.store.setKeyHash(key.hash, forHost: hostID)
        service.store.setRegisteredToken(tokenHex, forKeyHash: key.hash)
        service.store.setKinds(defaultKinds, forKeyHash: key.hash)
        kinds = defaultKinds
        state = .on
    }

    /// 使用者改這台主機要收的種類：以同一組配對向後台重送註冊。失敗維持原本的種類並說明;最後一個種類不能關。
    public func setKind(_ kind: PushKind, isOn: Bool) async {
        guard state == .on, !isUpdatingKinds, let service, let hostID,
              let keyHash = service.store.keyHash(forHost: hostID) else { return }
        var updated = kinds
        if isOn {
            updated.insert(kind)
        } else {
            updated.remove(kind)
        }
        guard updated != kinds, !updated.isEmpty else { return }
        isUpdatingKinds = true
        defer { isUpdatingKinds = false }
        if case .kindsUpdateFailed = problem { problem = nil }
        do {
            if service.settings.usesBackendKinds {
                // 後台的清單在用:以 PATCH 改這組配對的種類(只送清單有的代號),回來的值就是後台記的。
                let saved = try await service.session.updatePushPairing(keyHash: keyHash, kinds: service.settings.listed(updated))
                let result = saved.kinds.isEmpty ? updated : saved.kinds
                service.store.setKinds(result, forKeyHash: keyHash)
                kinds = result
            } else {
                let device = try service.device()
                let tokenHex = PushService.hex(try await service.platform.deviceToken())
                try await service.session.registerPushPairing(
                    keyHash: keyHash, deviceToken: tokenHex, environment: service.configuration.environment, device: device,
                    kinds: updated, profile: service.profile(forHost: hostID))
                service.store.setKinds(updated, forKeyHash: keyHash)
                service.store.setRegisteredToken(tokenHex, forKeyHash: keyHash)
                kinds = updated
            }
        } catch BackendError.signedOut {
            problem = .needsSignIn
        } catch {
            problem = .kindsUpdateFailed(DisplayedError(Self.describeKindsFailure(error), error: error))
        }
    }

    /// 使用者關閉開關：移除主機上這支裝置的配對(最後一支才連外掛),撤銷後台配對。主機連不上時維持開啟並說明。
    public func turnOff() async {
        guard state == .on, let service, let installer, let hostID else { return }
        problem = nil
        state = .turningOff
        do {
            try await installer.remove()
        } catch PushPluginError.pluginUninstallFailed(let message) {
            // 配對已移除(外掛沒有配對就什麼都不送),當成已關閉並說明。
            problem = .failed(DisplayedError(
                String(localized: "Notifications are off, but the notification helper couldn’t be removed: \(message)"),
                error: PushPluginError.pluginUninstallFailed(message)))
        } catch {
            state = .on
            problem = Self.problem(for: error)
            return
        }
        if let keyHash = service.store.keyHash(forHost: hostID) {
            // 主機上已沒有密鑰，撤銷失敗也不會再有推播。
            await service.revoke(keyHash: keyHash)
        }
        service.store.setKeyHash(nil, forHost: hostID)
        kinds = Self.fallbackDefaultKinds
        includePreview = false
        state = .off
    }

    /// 使用者改「通知帶內容」(#961):兩處都要寫——後台的配對旗標(決定通知用預覽當內文)與主機的配對檔(決定主機送不送預覽)。
    /// 打開時先寫後台、再寫主機(主機不送,後台旗標開著也沒有內容經過);主機失敗就把後台還原。
    /// 關閉時先寫主機(立刻不再送內容)、再寫後台。失敗維持原狀並說明。
    public func setIncludePreview(_ isOn: Bool) async {
        guard state == .on, supportsPreview, !isUpdatingPreview, isOn != includePreview, let service, let installer, let hostID,
              let keyHash = service.store.keyHash(forHost: hostID) else { return }
        isUpdatingPreview = true
        defer { isUpdatingPreview = false }
        if case .previewUpdateFailed = problem { problem = nil }
        let muted = muted()
        do {
            if isOn {
                try await service.session.updatePushPairing(keyHash: keyHash, includePreview: true)
                do {
                    try await installer.updateMuted(muted, includePreview: true)
                } catch {
                    _ = try? await service.session.updatePushPairing(keyHash: keyHash, includePreview: false)
                    throw error
                }
            } else {
                try await installer.updateMuted(muted, includePreview: false)
                try await service.session.updatePushPairing(keyHash: keyHash, includePreview: false)
            }
            service.store.setIncludePreview(isOn, forKeyHash: keyHash)
            includePreview = isOn
        } catch BackendError.signedOut {
            problem = .needsSignIn
        } catch PushPluginError.notPaired {
            // 主機上已沒有這支裝置的配對(被手動移除):與改靜音時相同,回到關閉並撤銷後台配對。
            service.store.setKeyHash(nil, forHost: hostID)
            includePreview = false
            state = .off
            problem = nil
            Task { await service.revoke(keyHash: keyHash) }
        } catch {
            problem = .previewUpdateFailed(DisplayedError(
                String(localized: "Couldn’t change whether notifications show a preview: \(error.localizedDescription)"), error: error))
        }
    }

    /// 使用者改「指令完成」推播(purrdr.host#246):只寫主機(每支裝置各自一個開關,後台不知道);其餘(靜音、帶內容)原樣不動。
    /// 失敗維持原狀並說明;主機上已沒有這支裝置的配對時與改靜音相同,回到關閉並撤銷後台配對。
    public func setNotifyShellDone(_ isOn: Bool) async {
        guard state == .on, supportsShellDone, !isUpdatingShellDone, isOn != notifyShellDone, let service, let installer, let hostID else { return }
        isUpdatingShellDone = true
        defer { isUpdatingShellDone = false }
        if case .shellDoneUpdateFailed = problem { problem = nil }
        do {
            try await installer.updateMuted(muted(), includePreview: nil, notifyShellDone: isOn)
            notifyShellDone = isOn
        } catch PushPluginError.notPaired {
            guard let keyHash = service.store.keyHash(forHost: hostID) else { return }
            service.store.setKeyHash(nil, forHost: hostID)
            state = .off
            problem = nil
            Task { await service.revoke(keyHash: keyHash) }
        } catch {
            problem = .shellDoneUpdateFailed(DisplayedError(
                String(localized: "Couldn’t change command-finished notifications: \(error.localizedDescription)"), error: error))
        }
    }

    /// 查這台主機的推播狀態(另有幾支裝置開著)。查不到就維持上次的結果，不顯示錯誤。
    public func refreshStatus() async {
        guard let installer, hostID != nil, let status = try? await installer.status() else { return }
        record(status)
    }

    /// 距離上次嘗試更新外掛至少這麼久才再試(#432;成功與失敗都算)。
    public static let pluginUpdateInterval: Duration = .seconds(24 * 60 * 60)
    private var lastPluginUpdateAttempt: ContinuousClock.Instant?

    /// 推播開著時，外掛版本落後就更新(#432,SSH 主機;主機服務自己更新，其安裝介面什麼都不做)。
    /// 頻率上限 `pluginUpdateInterval`;失敗不打擾使用者，下個間隔再試。
    @discardableResult
    public func updatePluginIfNeeded(now: ContinuousClock.Instant = .now) async -> Bool {
        guard state == .on, let installer else { return false }
        if let last = lastPluginUpdateAttempt, now - last < Self.pluginUpdateInterval { return false }
        lastPluginUpdateAttempt = now
        return (try? await installer.updatePluginIfNeeded()) ?? false
    }

    private func record(_ status: PushPluginStatus) {
        supportsPreview = status.supportsPreview
        supportsShellDone = status.supportsShellDone
        // 主機回報了(已有配對)就以它為準;沒配對時維持使用者目前的設定,重新配對才帶得出去。
        if status.supportsShellDone, let reported = status.notifyShellDone, !isUpdatingShellDone { notifyShellDone = reported }
        otherDevices = status.otherPairedDevices
        pluginAlreadyInstalled = status.pluginInstalled
    }

    /// 靜音清單改了：推播開著時改寫主機上的配對檔(iOS 在 app 能攔截前就顯示推播，靜音只能在主機端生效)。
    /// 主機上已沒有這支裝置的配對(被手動移除)就回到關閉並撤銷後台配對;其他失敗在這台主機列說明。
    public func syncMuted(_ muted: Set<String>) async {
        guard state == .on, let service, let installer, let hostID else { return }
        do {
            try await installer.updateMuted(muted)
            if case .mutedSyncFailed = problem { problem = nil }
        } catch PushPluginError.notPaired {
            guard let keyHash = service.store.keyHash(forHost: hostID) else { return }
            service.store.setKeyHash(nil, forHost: hostID)
            state = .off
            problem = nil
            Task { await service.revoke(keyHash: keyHash) }
        } catch {
            problem = .mutedSyncFailed(DisplayedError(
                String(localized: "Couldn’t update muted chats on this host: \(error.localizedDescription)"), error: error))
        }
    }

    /// 主機要知道這支裝置的推播 id 才會送其他來源的推播(舊配對沒登記過):重寫一次靜音清單,主機因此記下。
    /// 不動畫面狀態,失敗下次連線再試。
    func registerForSourcePushes() async {
        guard state == .on, let installer else { return }
        try? await installer.updateMuted(muted())
    }

    public func openSystemSettings() {
        service?.platform.openSettings()
    }

    private func stop(_ problem: Problem) {
        state = .off
        self.problem = problem
    }

    private static func deviceIDUnavailable(_ error: any Error) -> Problem {
        .deviceIDUnavailable(DisplayedError(String(localized: "Couldn’t read this device’s ID. Unlock this device and try again."), error: error))
    }

    static func problem(for error: any Error) -> Problem {
        switch error {
        case PushPluginError.hostServiceOutdated(let installed):
            .hostServiceOutdated(HostServiceUpdates.commands(installed: installed))
        case is PushDeviceIDError:
            deviceIDUnavailable(error)
        default:
            .failed(DisplayedError(describe(error), error: error))
        }
    }

    static func describeKindsFailure(_ error: any Error) -> String {
        switch error {
        case BackendError.unreachable:
            describe(error)
        case is PushDeviceIDError:
            String(localized: "Couldn’t read this device’s ID. Unlock this device and try again.")
        default:
            String(localized: "Couldn’t change which notifications this host sends: \(error.localizedDescription)")
        }
    }

    package static func describeTestFailure(_ error: any Error) -> String {
        switch error {
        case BackendError.unreachable:
            String(localized: "Couldn’t reach Purrdr’s server. Check your connection and try again.")
        case BackendError.signedOut:
            String(localized: "Couldn’t send the test notification because you’re signed out. Sign in again and try once more.")
        case PushTestNotificationError.notPaired:
            String(localized: "This device isn’t paired with the host for notifications any more, so they’re now off. Turn them on again.")
        case PushTestNotificationError.subscriptionRequired:
            String(localized: "Test notifications need Purrdr Plus.")
        case PushTestNotificationError.dailyLimitReached:
            String(localized: "Today’s notifications are used up, including test notifications. Try again tomorrow.")
        case PushTestNotificationError.rateLimited:
            String(localized: "You’ve sent too many notifications in a minute. Wait a moment and try again.")
        case PushTestNotificationError.apnsFailed:
            String(localized: "Apple’s notification service didn’t accept the test notification. Try again in a moment.")
        case PushTestNotificationError.curlMissing:
            String(localized: "The host needs curl to send a test notification.")
        case PushTestNotificationError.backendUnreachable:
            String(localized: "The host couldn’t reach Purrdr’s server. Check the host’s internet connection and try again.")
        default:
            // 系統或後台的原文使用者看不懂也幫不上忙:只說沒送出、稍後再試。
            String(localized: "Couldn’t send the test notification. Try again in a moment.")
        }
    }

    package static func describe(_ error: any Error) -> String {
        switch error {
        case PushPluginError.pluginInstallFailed(let message):
            String(localized: "Couldn’t install the notification helper: \(message)")
        case PushPluginError.pluginListFailed(let message):
            String(localized: "Couldn’t check notifications on this host. Make sure herdr is running there. \(message)")
        case HostServiceError.readOnlyDevice:
            String(localized: "This device is paired read-only with the host service, so it can’t turn on notifications there.")
        case BackendError.unreachable:
            String(localized: "Couldn’t reach Purrdr’s server. Check your connection and try again.")
        case BackendError.backend(_, PushKind.dailyLimitReachedCode, _):
            String(localized: "You’ve reached today’s limit for notification setups. Try again tomorrow.")
        case is HostServiceError, is HostServiceBridgeError, is SSHConnectionError:
            // 連線到主機的失敗(推播經主機服務,#932):用白話說下一步,不給使用者看函式庫的錯誤字串。
            String(localized: "Couldn’t turn on notifications. \(HostErrorText.message(for: error))")
        default:
            String(localized: "Couldn’t turn on notifications: \(error.localizedDescription)")
        }
    }
}

extension PushService: PushSettingsBacking {
    func fetchKindCatalog() async throws -> PushKindCatalog {
        try await session.pushKinds()
    }

    func syncPairingKinds() async {
        guard let device = try? device(),
              let records = try? await session.pushPairings(deviceID: device.id) else { return }
        noteBackendPairings(records)
        for record in records where store.host(forKeyHash: record.keyHash) != nil {
            // 「通知帶內容」以後台為準(重裝、別處改過);沒給種類的配對不覆蓋本機的種類。
            store.setIncludePreview(record.includePreview, forKeyHash: record.keyHash)
            if !record.kinds.isEmpty { store.setKinds(record.kinds, forKeyHash: record.keyHash) }
        }
        kindsChanged()
    }
}

/// 點通知時要開的畫面:payload 根層的 `pairing`(配對密鑰雜湊 → 主機)、`pane` 或主機服務的 `event`(後台組的,`raychiutw/purrdr.server` 的 `src/push.ts`)。
public struct PushRoute: Equatable, Sendable {
    public var keyHash: String
    public var paneID: String?
    /// 主機服務事件(#293,如 `host_service_updated`);有值時開那台主機的編輯頁，不開聊天(`test` 與 `daily_limit_reached` 例外,見上)。
    public var event: String?
    /// 帳號頁「傳送測試通知」(#328)的 `event`:只開 app,不開任何畫面。
    public static let testEvent = PushForegroundPresentation.testEvent
    /// 每日通知上限通知(#675)的 `event`:會員層級、不屬於哪個 Agent,開帳號頁。
    public static let dailyLimitEvent = PushKind.dailyLimitReachedCode
    /// 方案用量快用完(#707):根層 `agent` 指出哪個 Agent,開那台主機的主機首頁(用量圓環卡在用量區)。
    public static let usageAlertEvent = "usage_alert"
    /// 主機離線／已恢復(#707,只有 HTTPS 主機):開那台主機的主機頁。
    public static let hostOfflineEvent = "host_offline"
    public static let hostRecoveredEvent = "host_recovered"
    /// 新裝置待核准(#1016,purrdr.host#205):開那台主機的核准畫面。
    public static let deviceApprovalEvent = "device_approval"
    /// 主機服務通知(#293)的 `event` 都以此開頭(如 `host_service_updated`):開那台主機的編輯頁。
    public static let hostServiceEventPrefix = "host_service"
    /// `usage_alert` 的根層 `agent`(herdr 的名稱或後台的 Claude／Codex)。
    public var agent: String?

    public init(keyHash: String, paneID: String?, event: String? = nil, agent: String? = nil) {
        self.keyHash = keyHash
        self.paneID = paneID
        self.event = event
        self.agent = agent
    }

    public init?(userInfo: [AnyHashable: Any]) {
        guard let keyHash = userInfo["pairing"] as? String, !keyHash.isEmpty else { return nil }
        let event = (userInfo["event"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let agent = (userInfo["agent"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        self.init(keyHash: keyHash, paneID: userInfo["pane"] as? String, event: event, agent: agent)
    }
}

/// 點了推播通知 → 等畫面處理(`TopNavigationView` 收起 sheet、切換主機、開聊天)。
///
/// 以通知的 request id 去重：冷啟動時同一則通知可能送來兩次(行為規格 F14)。
@MainActor
@Observable
public final class PushNotificationRouter {
    /// 還沒處理的點擊;畫面處理完設回 `nil`。
    public var pending: PushRoute?
    @ObservationIgnored private var handled: Set<String> = []

    public init() {}

    public func receive(_ route: PushRoute, requestID: String) {
        guard handled.insert(requestID).inserted else { return }
        pending = route
    }
}
