import Foundation

/// 新增聊天時可選的模型與推理強度,以及預設值(`agent.launch_options`,purrdr.host#413)。
/// 清單與預設只來自主機;取不到(`isSupported == false`)時 app 不顯示選擇器、不提供手動輸入。
public struct AgentLaunchOptions: Sendable, Equatable {
    public struct Effort: Sendable, Equatable, Identifiable {
        public var value: String
        public var display: String
        /// 目錄附的標註(例如 Recommended)。
        public var badge: String?
        public var id: String { value }

        public init(value: String, display: String, badge: String? = nil) {
            self.value = value
            self.display = display
            self.badge = badge
        }
    }

    public struct Model: Sendable, Equatable, Identifiable {
        public var value: String
        public var display: String
        /// 不指定推理強度時這個模型的預設;讀不到是 `nil`。
        public var defaultEffort: String?
        /// 空 = 這個模型沒有推理強度可選。
        public var efforts: [Effort]
        public var id: String { value }

        public init(value: String, display: String, defaultEffort: String? = nil, efforts: [Effort] = []) {
            self.value = value
            self.display = display
            self.defaultEffort = defaultEffort
            self.efforts = efforts
        }
    }

    public var kind: String
    public var isSupported: Bool
    public var models: [Model]
    /// 不指定時 Agent 會用的模型;讀不到是 `nil`,畫面只寫「預設」。
    public var defaultModel: String?
    /// 續接時帶模型、推理強度是否真的生效。
    public var resumeAllowsModel: Bool
    public var resumeAllowsEffort: Bool
    /// 選的推理強度可能被主機環境的設定蓋過。
    public var effortMayBeIgnored: Bool

    public init(
        kind: String, isSupported: Bool = true, models: [Model] = [], defaultModel: String? = nil,
        resumeAllowsModel: Bool = false, resumeAllowsEffort: Bool = false, effortMayBeIgnored: Bool = false
    ) {
        self.kind = kind
        self.isSupported = isSupported
        self.models = models
        self.defaultModel = defaultModel
        self.resumeAllowsModel = resumeAllowsModel
        self.resumeAllowsEffort = resumeAllowsEffort
        self.effortMayBeIgnored = effortMayBeIgnored
    }

    /// 取不到清單:沒有任何選擇。
    public static func unsupported(kind: String) -> AgentLaunchOptions { AgentLaunchOptions(kind: kind, isSupported: false) }

    public func model(_ value: String?) -> Model? { models.first { $0.value == value } }
}
