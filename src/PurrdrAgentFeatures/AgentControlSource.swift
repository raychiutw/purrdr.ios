import PurrdrCore

/// 模型、推理強度與權限模式由誰控制:herdr 的 Pane,或其他對話來源(#1712)。兩者不同的地方都收在這裡,
/// 聊天 model 與畫面只讀結果,不各自判斷。
public enum AgentControlSource: Equatable, Sendable {
    case herdrPane
    case conversationSource

    /// 主機要另外宣告的能力;herdr 的 `agent_controls*` 旗標不代表其他來源也支援。
    var requiredFeature: HostServiceFeature? { self == .herdrPane ? nil : .agentSourceControls }

    /// herdr 另看 `agent_controls_switch`、`agent_controls_switch_working`,缺少時提示更新主機服務。
    var usesHerdrSwitchFlags: Bool { self == .herdrPane }

    /// 其他來源工作中能不能切由主機回報,不預先停用。
    var switchesWhileWorking: Bool { self == .conversationSource }

    /// herdr 用模型目錄;其他來源只用來源回報的清單。
    var readsModelCatalog: Bool { self == .herdrPane }

    /// 可選的模型。其他來源沒回報就是空的,不能切模型。
    func modelChoices(catalog: ModelCatalog, agentOffersModelChoice: Bool, reported: [ReportedModelOption]?) -> [ModelCatalogEntry] {
        switch self {
        case .herdrPane: agentOffersModelChoice ? catalog.models : []
        case .conversationSource: (reported ?? []).map { ModelCatalogEntry(id: $0.value, name: $0.display) }
        }
    }

    /// 目前模型不在清單裡時要不要另外列出。
    func listsUnknownCurrentModel(choices: [ModelCatalogEntry], agentOffersModelChoice: Bool) -> Bool {
        self == .herdrPane ? agentOffersModelChoice : !choices.isEmpty
    }

    /// 切換要送的值:herdr 送目錄名稱(主機也認 id),其他來源送來源回報的原值。
    func switchValue(of entry: ModelCatalogEntry) -> String { self == .herdrPane ? entry.name : entry.id }

    /// 切換中的目標值對到清單項目 id。
    func entryID(ofSwitchValue value: String, catalog: ModelCatalog) -> String? {
        self == .herdrPane ? catalog.entry(named: value)?.id : value
    }

    /// 模型清單下方的說明;可以挑模型時是 `nil`。
    func modelFootnote(
        lock: AgentControls.ModelChoiceLock?, agentKnown: Bool, agentOffersModelChoice: Bool, hasCurrentModel: Bool, hasChoices: Bool
    ) -> ModelFootnote? {
        if let lock { return .locked(lock) }
        switch self {
        case .herdrPane: return agentKnown && !agentOffersModelChoice ? .agentLacksModelChoice : nil
        case .conversationSource: return hasCurrentModel && !hasChoices ? .noOtherModels : nil
        }
    }

    /// 推理強度列。herdr 跟著模型清單;其他來源有推理強度值就列出目前值,能不能切另外決定停用。
    func effortRow(showsModelList: Bool, hasEffort: Bool, canSwitch: Bool, isSwitchingModel: Bool) -> EffortRow? {
        switch self {
        case .herdrPane: showsModelList ? EffortRow(isEnabled: !isSwitchingModel) : nil
        case .conversationSource: hasEffort ? EffortRow(isEnabled: canSwitch && !isSwitchingModel) : nil
        }
    }
}

public struct EffortRow: Equatable, Sendable {
    public var isEnabled: Bool

    public init(isEnabled: Bool) {
        self.isEnabled = isEnabled
    }
}

public enum ModelFootnote: Equatable, Sendable {
    case locked(AgentControls.ModelChoiceLock)
    case agentLacksModelChoice
    case noOtherModels
}
