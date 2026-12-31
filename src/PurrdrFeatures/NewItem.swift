import Foundation
import Observation
import PurrdrCore

/// 按「＋」能新增的一項:原本的新聊天,或某個對話來源的專案、Bot、Bot 群組。
public enum NewItemChoice: Hashable, Sendable {
    case chat
    case source(sourceID: String, kind: CreationKind)
}

public struct NewItemEntry: Equatable, Sendable, Identifiable {
    public var choice: NewItemChoice
    /// 有值就不能選,畫面寫原因。
    public var unavailable: CreationUnavailableReason?
    public var id: NewItemChoice { choice }

    public init(_ choice: NewItemChoice, unavailable: CreationUnavailableReason? = nil) {
        self.choice = choice
        self.unavailable = unavailable
    }
}

public struct NewItemSection: Equatable, Sendable, Identifiable {
    public var id: String
    /// 工具名稱;只有一段時不顯示。
    public var title: String?
    public var entries: [NewItemEntry]

    public init(id: String, title: String?, entries: [NewItemEntry]) {
        self.id = id
        self.title = title
        self.entries = entries
    }
}

/// 按「＋」之後怎麼走。
public enum NewItemPlan: Equatable, Sendable {
    /// 沒有對話來源可以新增:照原本的新增聊天(含主機缺工具時的設定步驟)。
    case existing
    /// 只有一種:不出選單、直接進表單。`unavailable` 是其他用不了的,表單附原因。
    case single(NewItemChoice, unavailable: [NewItemEntry])
    case menu([NewItemSection])

    /// - Parameters:
    ///   - chatToolName: 可以開原本的新聊天時,那個工具的名稱;不能開是 `nil`。
    public static func make(chatToolName: String?, catalog: CreationCatalog?) -> NewItemPlan {
        var sections: [NewItemSection] = []
        for source in catalog?.sources ?? [] {
            let entries = source.offers.map { NewItemEntry(.source(sourceID: source.id, kind: $0.kind), unavailable: $0.unavailable) }
            if !entries.isEmpty { sections.append(.init(id: "source.\(source.id)", title: source.name, entries: entries)) }
        }
        // 一種都用不了、也開不了聊天:走原本的設定引導,不給全灰的選單。
        guard !sections.isEmpty, chatToolName != nil || sections.flatMap(\.entries).contains(where: { $0.unavailable == nil })
        else { return .existing }
        if let chatToolName { sections.insert(.init(id: "chat", title: chatToolName, entries: [NewItemEntry(.chat)]), at: 0) }
        let entries = sections.flatMap(\.entries)
        let available = entries.filter { $0.unavailable == nil }
        if available.count == 1 { return .single(available[0].choice, unavailable: entries.filter { $0.unavailable != nil }) }
        if sections.count == 1 { sections[0].title = nil }
        return .menu(sections)
    }

    /// 這台主機能開原本的新聊天時,那個工具的名稱;不能開(缺工具、只有對話來源)是 `nil`。
    static func chatToolName(_ overview: HostOverview?) -> String? {
        guard let overview else { return String(localized: "Chats") }
        // 和新增聊天頁的阻擋同一條規則。
        guard NewChatBlocker(overview) == nil else { return nil }
        return overview.ades.purrdrManaged?.name ?? String(localized: "Chats")
    }

    public func offers(_ choice: NewItemChoice) -> Bool {
        switch self {
        case .existing: choice == .chat
        case .single(let only, _): only == choice
        case .menu(let sections): sections.contains { $0.entries.contains { $0.choice == choice && $0.unavailable == nil } }
        }
    }
}

/// 新增頁要畫什麼。
public enum NewItemRoute: Equatable, Sendable {
    case loading
    /// 原本的新增聊天(含缺工具時的設定步驟)。
    case chat
    case source(sourceID: String, kind: CreationKind)
    case chooser([NewItemSection])
}

extension NewItemPlan {
    /// - Parameters:
    ///   - choice: 「＋」選的那一種。
    ///   - heldForm: 這台主機上已經開著的表單:清單變了也留著它,輸入的內容才不會不見。
    ///   - isCatalogLoading: 有對話來源、但能新增什麼還沒讀到。
    public static func route(
        _ plan: NewItemPlan, choice: NewItemChoice?, hasPreselection: Bool, isCatalogLoading: Bool, heldForm: NewItemChoice?
    ) -> NewItemRoute {
        if let heldForm, choice == nil || choice == heldForm {
            switch heldForm {
            case .chat: return .chat
            case .source(let sourceID, let kind): return .source(sourceID: sourceID, kind: kind)
            }
        }
        if isCatalogLoading { return .loading }
        var picked: NewItemChoice?
        if let choice, plan.offers(choice) {
            picked = choice
        } else if hasPreselection, plan.offers(.chat) {
            // 「在此新增聊天」進來的。
            picked = .chat
        }
        switch plan {
        case .existing: return .chat
        case .single(let only, _): picked = picked ?? only
        case .menu(let sections):
            if picked == nil { return .chooser(sections) }
        }
        if case .source(let sourceID, let kind)? = picked { return .source(sourceID: sourceID, kind: kind) }
        return .chat
    }
}

/// 一台主機的對話來源能新增什麼;每台主機一份。
@MainActor
@Observable
public final class CreationCatalogModel {
    public private(set) var catalog: CreationCatalog?
    public private(set) var isLoaded = false
    /// 最近一次是讀失敗(和主機沒有這項能力的 `nil` 分開)。
    public private(set) var lastReadFailed = false
    public let creator: any SourceCreating

    public init(creator: any SourceCreating) {
        self.creator = creator
    }

    /// 讀不到時留著上次讀到的。
    public func load() async {
        do {
            catalog = try await creator.creationCatalog()
            lastReadFailed = false
        } catch is CancellationError {
            return
        } catch {
            lastReadFailed = true
        }
        isLoaded = true
    }

    public func source(_ id: String) -> CreationSource? { catalog?.sources.first { $0.id == id } }
}
