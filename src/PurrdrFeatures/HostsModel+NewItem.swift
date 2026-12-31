import PurrdrAgentFeatures
import PurrdrCore

extension HostsModel {
    /// 一種新增在各電腦上的結論(只看主機回報的能力,不看目前主機);讀的都是可觀察的狀態,畫面直接用。
    public func newItemComputers(for kind: NewItemKind) -> NewItemComputerList {
        NewItemComputerList(newItemHosts.map { (host: $0, support: NewItemSupport.of(kind, newItemFacts($0.id))) })
    }

    /// 新增表單可以列的電腦(還沒看能力)。
    var newItemHosts: [HostOption] { hostOptions { _ in true } }

    /// 讀一次各電腦能新增什麼(工具清單與對話來源)。連不上的電腦不擋其他台。
    public func loadNewItemComputers() async {
        await forEachNewItemHost { member in
            await member.adeStatusModel()?.refresh()
            await member.creationCatalogModel()?.load()
        }
    }

    /// 畫面開著時持續讀各電腦的工具清單。
    package func watchNewItemTools() async {
        await forEachNewItemHost { await $0.adeStatusModel()?.run() }
    }

    package func loadNewItemCatalogs() async {
        await forEachNewItemHost { await $0.creationCatalogModel()?.load() }
    }

    /// 各電腦同時跑;呼叫端取消時一起取消。
    private func forEachNewItemHost(_ body: @escaping @MainActor (HostMember) async -> Void) async {
        let tasks = newItemHosts.map { host in
            let member = member(for: host.id)
            return Task { await body(member) }
        }
        await withTaskCancellationHandler {
            for task in tasks { await task.value }
        } onCancel: {
            tasks.forEach { $0.cancel() }
        }
    }

    private func newItemFacts(_ host: HostSelection) -> NewItemComputerFacts {
        guard let overview = overview(for: host) else { return NewItemComputerFacts(link: .connecting, hasConnected: false) }
        let list = agentList.list(for: host)
        let link: NewItemComputerFacts.Link = switch overview.status {
        case .needsPairing: .needsPairing
        case .needsReconfirmation: .needsReconfirmation
        case .offline: .offline
        case .connecting: .connecting
        // 範例主機的狀態不看清單;清單還沒讀到前,有沒有對話來源還不知道。
        default: list?.phase == .loading ? .connecting : .connected
        }
        var needsUpdate = hostServiceVersion(of: host).map { $0 < HostServiceRequirement.minimumVersion } ?? false
        if case .hostServiceUpdateRequired? = list?.failureError as? HostServiceError { needsUpdate = true }
        let catalog = member(for: host).creationCatalogModel()
        let creation: NewItemComputerFacts.Creation = if let loaded = catalog?.catalog {
            .loaded(loaded)
        } else if let catalog {
            !catalog.isLoaded ? .reading : catalog.lastReadFailed ? .failed : .unsupported
        } else {
            .unsupported
        }
        return NewItemComputerFacts(
            link: link, needsHostServiceUpdate: needsUpdate, hasConnected: list?.updates.lastLoadedAt != nil,
            ades: overview.adesAreKnown || overview.adeReadFailed ? overview.ades : nil, hasSources: !overview.sources.isEmpty,
            creation: creation)
    }
}
