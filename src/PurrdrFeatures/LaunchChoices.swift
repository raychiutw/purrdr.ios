import PurrdrAgentFeatures
import PurrdrCore

/// 模型與推理強度能選什麼、預設是什麼;新增聊天與在其他來源新增共用。
public struct LaunchChoices {
    private let options: AgentLaunchOptions?
    private let model: String?
    private let allowsModel: Bool
    private let allowsEffort: Bool

    /// - Parameters:
    ///   - model: 選了的模型;`nil` = 不指定。
    ///   - allowsModel: 續接舊 session 時主機說帶模型不生效是 `false`;`allowsEffort` 同理。
    public init(options: AgentLaunchOptions?, model: String?, allowsModel: Bool = true, allowsEffort: Bool = true) {
        self.options = options.flatMap { $0.isSupported && !$0.models.isEmpty ? $0 : nil }
        self.model = model
        self.allowsModel = allowsModel
        self.allowsEffort = allowsEffort
    }

    public var showsModelRow: Bool { options != nil && allowsModel }

    public var modelChoices: [AgentLaunchOptions.Model] { showsModelRow ? options?.models ?? [] : [] }

    /// 沒選模型時 Agent 會用的模型的顯示名稱;主機沒回報預設就是 `nil`(畫面只寫「預設」)。
    public var defaultModelDisplay: String? { options?.model(options?.defaultModel)?.display }

    /// 要列推理強度的那個模型:選的,沒選就是主機回報的預設模型(不知道預設就不猜)。
    private var effortModel: AgentLaunchOptions.Model? { options?.model(model ?? options?.defaultModel) }

    public var showsEffortRow: Bool { allowsEffort && effortModel?.efforts.isEmpty == false }

    public var effortChoices: [AgentLaunchOptions.Effort] { showsEffortRow ? named(effortModel?.efforts ?? []) : [] }

    public var defaultEffortDisplay: String? {
        guard let value = effortModel?.defaultEffort else { return nil }
        return named(effortModel?.efforts ?? []).first { $0.value == value }?.display
    }

    /// 認得的等級用聊天推理強度頁的同一份名稱,不認得的照主機給的。
    private func named(_ efforts: [AgentLaunchOptions.Effort]) -> [AgentLaunchOptions.Effort] {
        efforts.map {
            var effort = $0
            effort.display = AgentControls.knownEffortName(of: $0.value) ?? $0.display
            return effort
        }
    }

    /// 選的推理強度可能被主機環境設定蓋過。
    public var effortMayBeIgnored: Bool { options?.effortMayBeIgnored ?? false }
}
