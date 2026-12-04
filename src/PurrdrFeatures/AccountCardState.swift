import PurrdrCore

/// 設定根頁帳號卡的內容(#852、ADR-0025):已登入、沒登入、讀取中、後台連不上。
enum AccountCardState: Equatable {
    case signedIn(name: String?, hasPlus: Bool)
    case signedOut
    case loading
    case unreachable

    /// 卡片上的名稱;文字由畫面本地化(字串要是字面值,字串表才抽得到)。
    enum Title: Equatable {
        case name(String)
        case purrdrMember
        case signInOrJoin
        case account
    }

    /// 名稱下面的一行副標。
    enum Subtitle: Equatable {
        case plusActive
        case member
        case unreachable
    }

    init(phase: MemberModel.Phase, isWorking: Bool, hasPlus: Bool) {
        switch phase {
        case .signedIn(let member): self = .signedIn(name: member.accountName, hasPlus: hasPlus)
        case .signedOut: self = .signedOut
        case .unknown: self = isWorking ? .loading : .unreachable
        }
    }

    var title: Title {
        switch self {
        case .signedIn(let name, _): name.map(Title.name) ?? .purrdrMember
        case .signedOut: .signInOrJoin
        case .loading, .unreachable: .account
        }
    }

    var subtitle: Subtitle? {
        switch self {
        case .signedIn(_, let hasPlus): hasPlus ? .plusActive : .member
        case .unreachable: .unreachable
        case .signedOut, .loading: nil
        }
    }
}
