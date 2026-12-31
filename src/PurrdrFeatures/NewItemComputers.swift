import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 按「＋」能新增的種類。
public enum NewItemKind: Hashable, CaseIterable, Sendable {
    case chat
    case project
    case bot
    case botGroup

    public init(_ kind: CreationKind) {
        self = switch kind {
        case .project: .project
        case .bot: .bot
        case .botGroup: .botGroup
        }
    }

    /// 對話來源的種類;`.chat` 沒有。
    public var creationKind: CreationKind? {
        switch self {
        case .chat: nil
        case .project: .project
        case .bot: .bot
        case .botGroup: .botGroup
        }
    }
}

/// 有這個工具、但現在不能選的原因。
public enum NewItemComputerReason: Equatable, Sendable {
    case offline
    case notPaired
    case needsCheck
    case hostServiceUpdate
    case toolTooOld(name: String)
    case toolNotReady(name: String)
    case source(CreationUnavailableReason)
}

/// 一台電腦對一種新增的結論。
public enum NewItemSupport: Equatable, Sendable {
    case available
    /// 列出但不能選。
    case unavailable(NewItemComputerReason)
    /// 沒有對應的工具:不列。
    case absent
    /// 還在讀:先不下結論。
    case reading
}

/// 判斷一台電腦能不能新增要看的事。
public struct NewItemComputerFacts: Equatable, Sendable {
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
    public static func of(_ kind: NewItemKind, _ facts: NewItemComputerFacts) -> NewItemSupport {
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
        return kind.creationKind.map(facts.source) ?? facts.chat
    }
}

extension NewItemComputerFacts {
    /// 手上讀到的內容看得出沒有這個工具。
    fileprivate func lacks(_ kind: NewItemKind) -> Bool {
        guard let kind = kind.creationKind else {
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

    /// 哪個來源能新增這一種;`preferred` 能就用它。
    package func sourceID(offering kind: CreationKind, preferring preferred: String? = nil) -> String? {
        let usable = sources.filter { $0.offers.contains { $0.kind == kind && $0.unavailable == nil } }
        return usable.first { $0.id == preferred }?.id ?? usable.first?.id
    }
}

/// 表單第一格的一列。
public struct NewItemComputer: Equatable, Sendable, Identifiable {
    public var host: HostOption
    /// 有值就不能選,畫面寫原因。
    public var reason: NewItemComputerReason?
    public var id: HostSelection { host.id }
}

/// 一種新增在各電腦上的結論:表單第一格與 #1739 的「＋」都讀它。
public struct NewItemComputerList: Equatable, Sendable {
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

    /// 有對應工具的電腦。
    public var computers: [NewItemComputer] { rows(selected: nil) }

    /// 畫面列的電腦:有對應工具的,加上選好的那一台(正在重讀時也不消失)。
    public func rows(selected: HostSelection?) -> [NewItemComputer] {
        entries.compactMap { entry in
            switch entry.support {
            case .available: NewItemComputer(host: entry.host)
            case .unavailable(let reason): NewItemComputer(host: entry.host, reason: reason)
            case .reading, .absent: entry.host.id == selected ? NewItemComputer(host: entry.host) : nil
            }
        }
    }

    /// 清單上所有電腦(含沒有工具的):選好的那台還在不在看它。
    package var known: Set<HostSelection> { Set(entries.map(\.host.id)) }

    public var isReading: Bool { entries.contains { $0.support == .reading } }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entries.map(\.host) == rhs.entries.map(\.host) && lhs.entries.map(\.support) == rhs.entries.map(\.support)
    }

    /// 能選的電腦,照清單順序。
    public var usable: [HostSelection] { computers.filter { $0.reason == nil }.map(\.id) }

    /// 預設選哪一台:目前主機;它不能用就第一台能用的。目前主機還在讀就等它,不先跳到別台。
    public func pick(preferred: HostSelection) -> Pick {
        if entries.contains(where: { $0.host.id == preferred && $0.support == .reading }) { return .reading }
        if usable.contains(preferred) { return .host(preferred) }
        if let first = usable.first { return .host(first) }
        return isReading ? .reading : .none
    }
}

/// 使用者自己打的字:換電腦時帶到新的表單。`nil` 是那一種表單沒有這一欄。
struct NewItemDraft: Equatable {
    var name: String?
    var message: String?
    var workspaceName: String?
    var tabName: String?
    var newWorkspaceName: String?

    /// `other` 有的欄位蓋過來,沒有的留著。
    mutating func merge(_ other: NewItemDraft) {
        name = other.name ?? name
        message = other.message ?? message
        workspaceName = other.workspaceName ?? workspaceName
        tabName = other.tabName ?? tabName
        newWorkspaceName = other.newWorkspaceName ?? newWorkspaceName
    }
}

/// 一個新增頁:哪一台電腦、開著哪一份表單、換電腦時帶走什麼。
///
/// 選好的電腦只有使用者能換(或它從清單上刪掉):斷線重連、清單重讀都不動它,打好的字才不會不見。
@MainActor
@Observable
public final class NewItemPageModel {
    public private(set) var selection: HostSelection?
    /// 這一頁開的是哪一種:清單晚到、重讀、換電腦都不換。
    public private(set) var heldKind: NewItemKind?
    private var chat: (host: HostSelection, model: NewChatModel)?
    private var source: (host: HostSelection, model: SourceCreationModel)?
    private var carried = NewItemDraft()

    /// - Parameter preselected: 從某台電腦的 Workspace 按新增時的那一台。
    public init(preselected: HostSelection?) {
        selection = preselected
    }

    /// 清單變了:還沒選(或選的那台刪掉了)才挑預設。
    public func settle(_ list: NewItemComputerList, preferred: HostSelection) {
        if let selection, list.known.contains(selection) { return }
        if selection != nil { _ = leaveForms() }
        selection = if case .host(let host) = list.pick(preferred: preferred) { host } else { nil }
    }

    /// 使用者換電腦。回傳可以丟掉的對話來源表單(結果不明的那一份不回,留著)。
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
    }

    public func hold(source model: SourceCreationModel, on host: HostSelection) {
        guard sourceForm(on: host, kind: model.kind) == nil else { return }
        // 結果不明的那一份原樣回來:內容與請求要對得上。
        if !model.mayAlreadyBeCreated, !model.holdsNotice { model.apply(carried) }
        source = (host, model)
        heldKind = NewItemKind(model.kind)
    }

    public func chatForm(on host: HostSelection) -> NewChatModel? {
        chat?.host == host ? chat?.model : nil
    }

    public func sourceForm(on host: HostSelection, kind: CreationKind) -> SourceCreationModel? {
        source?.host == host && source?.model.kind == kind ? source?.model : nil
    }


}
