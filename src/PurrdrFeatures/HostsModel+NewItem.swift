import PurrdrAgentFeatures
import PurrdrCore

extension HostsModel {
    /// 一種新增在各主機上的結論(只看主機回報的能力,不看目前主機);讀的都是可觀察的狀態,畫面直接用。
    public func newItemHosts(for kind: NewItemKind) -> NewItemHostList {
        NewItemHostList(newItemHostOptions.map { (host: $0, support: NewItemSupport.of(kind, NewItemHostFacts(of: $0.id, in: self))) })
    }

    /// 一個分頁的「＋」現在列哪幾種:要至少一台主機已知有對應工具,或還留著結果不明的那一份。
    /// 「聊天」只在每台主機都確定沒有它的工具、而且有別的能新增時才不列;一種都沒有時留著,由新增頁說明怎麼設定。
    public func newItemKinds(in list: ChatListKind) -> [NewItemKind] {
        let kinds = NewItemKind.kinds(in: list)
        let others = kinds.filter { $0 != .chat && (isKnownToOffer($0) || !newItemKeptHosts(for: $0).isEmpty) }
        guard kinds.contains(.chat) else { return others }
        let chat = newItemHosts(for: .chat)
        return chat.hosts.isEmpty && !chat.isReading && !others.isEmpty ? others : [.chat] + others
    }

    /// 從沒讀到過工具的主機(例如一直離線)只列在表單裡,不算數。
    private func isKnownToOffer(_ kind: NewItemKind) -> Bool {
        newItemHostOptions.contains { host in
            let facts = NewItemHostFacts(of: host.id, in: self)
            return switch NewItemSupport.of(kind, facts) {
            case .available, .unavailable: !facts.lacks(kind)
            case .absent, .reading: false
            }
        }
    }

    /// 可能還會多出一種:要等它讀完才知道「＋」該不該問。
    func isReadingNewItemKinds(in list: ChatListKind) -> Bool {
        NewItemKind.kinds(in: list).contains { kind in
            kind != .chat && !isKnownToOffer(kind) && newItemHosts(for: kind).isReading
        }
    }

    /// 還留著結果不明那一份的主機。
    func newItemKeptHosts(for kind: NewItemKind) -> [HostSelection] {
        guard case .source(let kind) = kind else { return [] }
        return newItemHostOptions.map(\.id).filter { creationForms(for: $0).kept(kind) != nil }
    }

    /// Bot 分頁沒有主機能用 Bot 時的提示(#1740)。
    public var botSetup: BotSetup {
        let kept = newItemKeptHosts(for: .bot) + newItemKeptHosts(for: .botGroup)
        return BotSetup.of(newItemHostOptions.map { host in
            BotSetupHost(
                host: host, facts: NewItemHostFacts(of: host.id, in: self),
                isReadOnly: overview(for: host.id)?.isReadOnlyDevice == true, keepsDraft: kept.contains(host.id))
        })
    }

    /// 新增表單可以列的主機(還沒看能力)。
    var newItemHostOptions: [HostOption] { hostOptions { _ in true } }

    /// 讀一次各主機能新增什麼(工具清單與對話來源)。連不上的主機不擋其他台。
    public func loadNewItemHosts() async {
        await forEachNewItemHost { member in
            await member.adeStatusModel()?.refresh()
            await member.creationCatalogModel()?.load()
        }
    }

    /// 新增表單的「再試一次」:讀不到的主機重新連線,工具清單與能新增什麼重讀。
    package func retryNewItemHosts() async {
        for host in newItemHostOptions { agentList.list(for: host.id)?.retry() }
        await loadNewItemHosts()
    }

    /// 畫面開著時持續讀各主機的工具清單。
    package func watchNewItemTools() async {
        await forEachNewItemHost { await $0.adeStatusModel()?.run() }
    }

    package func loadNewItemCatalogs() async {
        await forEachNewItemHost { await $0.creationCatalogModel()?.load() }
    }

    /// 各主機同時跑;呼叫端取消時一起取消。
    private func forEachNewItemHost(_ body: @escaping @MainActor (HostMember) async -> Void) async {
        let tasks = newItemHostOptions.map { host in
            let member = member(for: host.id)
            return Task { await body(member) }
        }
        await withTaskCancellationHandler {
            for task in tasks { await task.value }
        } onCancel: {
            tasks.forEach { $0.cancel() }
        }
    }
}

extension NewItemHostFacts {
    /// 一台主機現在的狀態。
    @MainActor fileprivate init(of host: HostSelection, in hosts: HostsModel) {
        guard let overview = hosts.overview(for: host) else {
            self.init(link: .connecting, hasConnected: false)
            return
        }
        let list = hosts.agentList.list(for: host)
        let link: Link = switch overview.status {
        case .needsPairing: .needsPairing
        case .needsReconfirmation: .needsReconfirmation
        case .offline: .offline
        case .connecting: .connecting
        // 範例主機的狀態不看清單;清單還沒讀到前,有沒有對話來源還不知道。
        default: list?.phase == .loading ? .connecting : .connected
        }
        var needsUpdate = hosts.hostServiceVersion(of: host).map { $0 < HostServiceRequirement.minimumVersion } ?? false
        if case .hostServiceUpdateRequired? = list?.failureError as? HostServiceError { needsUpdate = true }
        let catalog = hosts.member(for: host).creationCatalogModel()
        let creation: Creation = if let loaded = catalog?.catalog {
            .loaded(loaded)
        } else if let catalog {
            !catalog.isLoaded ? .reading : catalog.lastReadFailed ? .failed : .unsupported
        } else {
            .unsupported
        }
        self.init(
            link: link, needsHostServiceUpdate: needsUpdate, hasConnected: list?.updates.lastLoadedAt != nil,
            ades: overview.adesAreKnown || overview.adeReadFailed ? overview.ades : nil, hasSources: !overview.sources.isEmpty,
            creation: creation)
    }
}
