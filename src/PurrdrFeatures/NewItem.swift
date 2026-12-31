import Foundation
import Observation
import PurrdrCore

/// 新增頁要畫什麼。
public enum NewItemRoute: Equatable, Sendable {
    case loading
    /// `.chat` 含缺工具時的設定步驟。
    case form(NewItemKind)
    /// 沒經過「＋」選單進來(鍵盤快捷鍵等)、又不只一種可新增:先問。
    case chooser([NewItemKind], isReading: Bool)

    /// 要開哪一種表單;載入中與選單是 `nil`。
    var kind: NewItemKind? {
        if case .form(let kind) = self { kind } else { nil }
    }

    /// - Parameters:
    ///   - chosen: 「＋」選的那一種。
    ///   - held: 開著的表單:清單晚到、重讀都不換。
    ///   - hasPreselection: 「在此新增聊天」進來的。
    ///   - offered: 這個分頁現在能列的種類(`HostsModel.newItemKinds(in:)`)。
    ///   - isReading: 還有主機在讀,可能多出別的種類。
    public static func of(
        chosen: NewItemKind?, held: NewItemKind?, hasPreselection: Bool, offered: [NewItemKind], isReading: Bool
    ) -> NewItemRoute {
        if let chosen { return .form(chosen) }
        if let held { return .form(held) }
        if hasPreselection { return .form(.chat) }
        // 還在讀時,已知的那幾種先能點,不替使用者決定開哪一種。
        if offered.count > 1 || (isReading && !offered.isEmpty) { return .chooser(offered, isReading: isReading) }
        if isReading { return .loading }
        // 一種都沒有(只會發生在聊天分頁):原本的新增聊天會說明怎麼設定。
        return .form(offered.first ?? .chat)
    }
}

/// 頂列「＋」按下去做什麼。
public enum NewItemPlusAction: Equatable, Sendable {
    /// 選單;`isReading` 多一列載入中。
    case menu([NewItemKind], isReading: Bool)
    case form(NewItemKind)
    /// 一種都還不知道:開新增頁,由它說明或載入。
    case page

    public static func of(kinds: [NewItemKind], isReading: Bool) -> NewItemPlusAction {
        if kinds.count > 1 || (isReading && !kinds.isEmpty) { return .menu(kinds, isReading: isReading) }
        return kinds.first.map(NewItemPlusAction.form) ?? .page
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
