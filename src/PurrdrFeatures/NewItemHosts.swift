import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 按「＋」能新增的種類。
public enum NewItemKind: Hashable, Sendable {
    case chat
    case source(CreationKind)

    public static let project = Self.source(.project)
    public static let bot = Self.source(.bot)
    public static let botGroup = Self.source(.botGroup)

    /// 一個聊天分頁的「＋」能有的種類,依選單順序。
    static func kinds(in list: ChatListKind) -> [NewItemKind] {
        [.chat, .project, .bot, .botGroup].filter { $0.listKind == list }
    }

    /// 在哪個聊天分頁新增。
    var listKind: ChatListKind {
        switch self {
        case .chat, .source(.project): .chats
        case .source(.bot), .source(.botGroup): .bots
        }
    }
}

/// 有這個工具、但現在不能選的原因。
public enum NewItemHostReason: Equatable, Sendable {
    case offline
    case notPaired
    case needsCheck
    case hostServiceUpdate
    case toolTooOld(name: String)
    case toolNotReady(name: String)
    case source(CreationUnavailableReason)
    /// 選好之後那台沒有工具了。
    case toolMissing
    /// 選好的那台正在重新讀取。
    case connecting
}

/// 一台主機對一種新增的結論。
public enum NewItemSupport: Equatable, Sendable {
    case available
    /// 列出但不能選。
    case unavailable(NewItemHostReason)
    /// 沒有對應的工具:不列。
    case absent
    /// 還在讀:先不下結論。
    case reading
}

/// 判斷一台主機能不能新增要看的事。
public struct NewItemHostFacts: Equatable, Sendable {
    public enum Link: Equatable, Sendable {
        case connecting
        case connected
        case offline
        case needsPairing
        case needsReconfirmation
    }

    /// 對話來源能新增什麼讀到哪了。
    public enum Creation: Equatable, Sendable {
        case reading
        /// 主機服務沒有新增這項能力。
        case unsupported
        case failed
        case loaded(CreationCatalog)
    }

    public var link: Link
    public var needsHostServiceUpdate: Bool
    /// 讀到過這台主機:離線時才敢說它沒有某個工具。
    public var hasConnected: Bool
    /// 工具清單;還在讀是 `nil`。
    public var ades: HostADEs?
    /// 主機清單帶的對話來源不是空的。
    public var hasSources: Bool
    public var creation: Creation

    public init(
        link: Link, needsHostServiceUpdate: Bool = false, hasConnected: Bool = true, ades: HostADEs? = nil, hasSources: Bool = false,
        creation: Creation = .reading
    ) {
        self.link = link
        self.needsHostServiceUpdate = needsHostServiceUpdate
        self.hasConnected = hasConnected
        self.ades = ades
        self.hasSources = hasSources
        self.creation = creation
    }
}

extension NewItemSupport {
    public static func of(_ kind: NewItemKind, _ facts: NewItemHostFacts) -> NewItemSupport {
        switch facts.link {
        case .needsPairing: return .unavailable(.notPaired)
        case .needsReconfirmation: return .unavailable(.needsCheck)
        case .offline, .connecting, .connected: break
        }
        // 讀到過、而且確定沒有這個工具:離線或要更新也不列。
        if facts.hasConnected, facts.lacks(kind) { return .absent }
        if facts.needsHostServiceUpdate { return .unavailable(.hostServiceUpdate) }
        switch facts.link {
        case .offline: return .unavailable(.offline)
        case .connecting: return .reading
        default: break
        }
        return switch kind {
        case .chat: facts.chat
        case .source(let kind): facts.source(kind)
        }
    }
}

extension NewItemHostFacts {
    /// 手上讀到的內容看得出沒有這個工具。
    func lacks(_ kind: NewItemKind) -> Bool {
        guard case .source(let kind) = kind else {
            guard let ades else { return false }
            guard let tool = ades.purrdrManaged else { return true }
            return tool.status.state == .notInstalled
        }
        if case .loaded(let catalog) = creation { return catalog.offers(kind).isEmpty }
        return !hasSources
    }

    fileprivate var chat: NewItemSupport {
        guard let ades else { return .reading }
        if ades.newChat == .available { return .available }
        guard let tool = ades.purrdrManaged, tool.status.state != .notInstalled else { return .absent }
        return .unavailable(tool.needsUpdate ? .toolTooOld(name: tool.name) : .toolNotReady(name: tool.name))
    }

    fileprivate func source(_ kind: CreationKind) -> NewItemSupport {
        switch creation {
        case .loaded(let catalog):
            let offers = catalog.offers(kind)
            if offers.contains(where: { $0.unavailable == nil }) { return .available }
            return offers.first?.unavailable.map { .unavailable(.source($0)) } ?? .absent
        case .reading: return hasSources ? .reading : .absent
        case .unsupported: return hasSources ? .unavailable(.hostServiceUpdate) : .absent
        case .failed: return hasSources ? .unavailable(.source(.other)) : .absent
        }
    }
}

extension CreationCatalog {
    fileprivate func offers(_ kind: CreationKind) -> [CreationOffer] {
        sources.flatMap(\.offers).filter { $0.kind == kind }
    }

    /// 哪個來源能新增這一種。
    package func sourceID(offering kind: CreationKind) -> String? {
        sources.first { $0.offers.contains { $0.kind == kind && $0.unavailable == nil } }?.id
    }
}

/// 表單第一格的一列。
public struct NewItemHost: Equatable, Sendable, Identifiable {
    public var host: HostOption
    /// 有值就不能選,畫面寫原因。
    public var reason: NewItemHostReason?
    public var id: HostSelection { host.id }
}

/// 一種新增在各主機上的結論:表單第一格與 #1739 的「＋」都讀它。
public struct NewItemHostList: Equatable, Sendable {
    public enum Pick: Equatable, Sendable {
        case host(HostSelection)
        /// 還在讀,先不決定。
        case reading
        case none
    }

    private var entries: [(host: HostOption, support: NewItemSupport)]

    public init(_ supports: [(host: HostOption, support: NewItemSupport)]) {
        entries = supports
    }

    /// 有對應工具的主機。
    public var hosts: [NewItemHost] { rows(selected: nil) }

    /// 畫面列的主機:有對應工具的,加上選好的那一台(正在重讀時也不消失)。
    /// - Parameter preferred: 還沒選、正在等它讀完的那一台,先列出來。
    public func rows(selected: HostSelection?, waitingFor preferred: HostSelection? = nil) -> [NewItemHost] {
        entries.compactMap { entry in
            let isShown = entry.host.id == selected || (selected == nil && entry.host.id == preferred && entry.support == .reading)
            return switch entry.support {
            case .available: NewItemHost(host: entry.host)
            case .unavailable(let reason): NewItemHost(host: entry.host, reason: reason)
            case .reading: isShown ? NewItemHost(host: entry.host, reason: .connecting) : nil
            case .absent: isShown ? NewItemHost(host: entry.host, reason: .toolMissing) : nil
            }
        }
    }

    /// 這台主機現在能不能送出:聊天與專案、Bot、Bot 群組共用。
    func allowsSubmit(on host: HostSelection) -> Bool {
        entries.contains { $0.host.id == host && $0.support == .available }
    }

    /// 清單上所有主機(含沒有工具的):選好的那台還在不在看它。
    package var known: Set<HostSelection> { Set(entries.map(\.host.id)) }

    public var isReading: Bool { entries.contains { $0.support == .reading } }

    /// 這台主機還在讀。
    func isReading(_ host: HostSelection) -> Bool {
        entries.contains { $0.host.id == host && $0.support == .reading }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entries.map(\.host) == rhs.entries.map(\.host) && lhs.entries.map(\.support) == rhs.entries.map(\.support)
    }

    /// 能選的主機,照清單順序。
    public var usable: [HostSelection] { hosts.filter { $0.reason == nil }.map(\.id) }

    /// 預設選哪一台:目前主機;它不能用就第一台能用的。目前主機還在讀就等它,不先跳到別台。
    public func pick(preferred: HostSelection) -> Pick {
        if isReading(preferred) { return .reading }
        if usable.contains(preferred) { return .host(preferred) }
        if let first = usable.first { return .host(first) }
        return isReading ? .reading : .none
    }
}

/// 換主機時帶到新表單的:名稱與第一則訊息;其餘回到那台主機的預設。`nil` 是那一種表單沒有這一欄。
struct NewItemDraft: Equatable {
    var name: String?
    var message: String?

    /// `other` 有的欄位蓋過來,沒有的留著。
    mutating func merge(_ other: NewItemDraft) {
        name = other.name ?? name
        message = other.message ?? message
    }
}

/// 一個新增頁:哪一台主機、開著哪一份表單、換主機時帶走什麼。
///
/// 選好的主機只有使用者能換(或它從清單上刪掉):斷線重連、清單重讀都不動它,打好的字才不會不見。
@MainActor
@Observable
public final class NewItemPageModel {
    public private(set) var selection: HostSelection?
    /// 這一頁開的是哪一種:清單晚到、重讀、換主機都不換。
    public private(set) var heldKind: NewItemKind?
    private var chat: (host: HostSelection, model: NewChatModel)?
    private var source: (host: HostSelection, model: SourceCreationModel)?
    private var carried = NewItemDraft()
    private var list: NewItemHostList?

    /// - Parameter preselected: 從某台主機的 Workspace 按新增時的那一台。
    public init(preselected: HostSelection?) {
        selection = preselected
    }

    /// 清單變了:表單跟著能不能送;還沒選(或選的那台刪掉了)才挑預設。
    /// - Parameter kept: 還留著結果不明那一份的主機,回來時先選它。
    public func settle(_ list: NewItemHostList, preferred: HostSelection, kept: [HostSelection] = []) {
        self.list = list
        defer { gateForms() }
        if let selection, list.known.contains(selection) { return }
        if selection != nil { _ = leaveForms() }
        if let host = kept.contains(preferred) ? preferred : kept.first(where: list.known.contains) {
            selection = host
        } else {
            selection = if case .host(let host) = list.pick(preferred: preferred) { host } else { nil }
        }
    }

    private func gateForms() {
        guard let list else { return }
        if let chat { chat.model.hostAllowsSubmit = list.allowsSubmit(on: chat.host) }
        if let source { source.model.hostAllowsSubmit = list.allowsSubmit(on: source.host) }
    }

    /// 使用者換主機。回傳可以丟掉的對話來源表單(結果不明的那一份不回,留著)。
    public func select(_ host: HostSelection) -> SourceCreationModel? {
        guard host != selection else { return nil }
        let released = leaveForms()
        selection = host
        return released
    }

    private func leaveForms() -> SourceCreationModel? {
        defer { (chat, source) = (nil, nil) }
        if let chat { carried.merge(chat.model.draft) }
        guard let model = source?.model else { return nil }
        carried.merge(model.draft)
        return model.mayAlreadyBeCreated || model.holdsNotice ? nil : model
    }

    public func hold(chat model: NewChatModel, on host: HostSelection) {
        guard chatForm(on: host) == nil else { return }
        model.apply(carried)
        chat = (host, model)
        heldKind = .chat
        gateForms()
    }

    public func hold(source model: SourceCreationModel, on host: HostSelection) {
        guard sourceForm(on: host, kind: model.kind) == nil else { return }
        // 結果不明的那一份原樣回來:內容與請求要對得上。
        if !model.mayAlreadyBeCreated, !model.holdsNotice { model.apply(carried) }
        source = (host, model)
        heldKind = .source(model.kind)
        gateForms()
    }

    public func chatForm(on host: HostSelection) -> NewChatModel? {
        chat?.host == host ? chat?.model : nil
    }

    public func sourceForm(on host: HostSelection, kind: CreationKind) -> SourceCreationModel? {
        source?.host == host && source?.model.kind == kind ? source?.model : nil
    }
}

/// 選好主機之後,第一格下面放什麼。
enum NewItemContent: Equatable {
    case form
    /// 聊天:不能新增時的說明與設定。
    case blocked
    /// 還在讀:整頁只有骨架。
    case loading
    case hostsOnly

    static func of(selection: HostSelection?, list: NewItemHostList, hasForm: Bool, formHasInput: Bool, isBlocked: Bool) -> NewItemContent {
        if selection == nil, list.isReading { return .loading }
        // 不能新增時先說明,不讓使用者填完才失敗(#1716);打了字就留著表單,原因寫在主機那一列。
        if isBlocked, !formHasInput, selection != nil || list.usable.isEmpty { return .blocked }
        guard let selection else { return .hostsOnly }
        if hasForm { return .form }
        return list.usable.contains(selection) || list.isReading(selection) ? .loading : .hostsOnly
    }
}

/// 開著的表單現在畫什麼(#1749):讀完之前整張只有骨架;讀不到或主機不能用時換成主機、原因與重試。
/// 讀完過就一直是表單(中途斷線時輸入的內容要看得到)。
enum NewItemFormPhase: Equatable {
    case loading
    case failed
    case ready

    /// - Parameter host: 選好的主機不能用的原因。
    static func of(
        hasLoaded: Bool, hasAttempted: Bool, isLoading: Bool, hasFailure: Bool, host: NewItemHostReason?
    ) -> NewItemFormPhase {
        if hasLoaded { return .ready }
        if hasFailure || (host != nil && host != .connecting) { return .failed }
        // 讀過卻沒有結果(被取消)也給重試,不停在骨架。
        return host == .connecting || isLoading || !hasAttempted ? .loading : .failed
    }
}
