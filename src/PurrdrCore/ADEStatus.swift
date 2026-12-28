/// 主機上的一個 ADE(herdr 或其他工具)。名稱、狀態與版本都由主機給。
public struct ADEStatus: Sendable, Equatable, Hashable, Identifiable {
    public enum State: Sendable, Equatable, Hashable, CaseIterable {
        case available
        case notRunning
        case reconnectRequired
        case unsupportedVersion
        case notPaired
        case notInstalled
        /// 主機判斷不出來,或不認得的值(較新的主機服務)。不可當成沒安裝。
        case unknown
    }

    public static let herdrID = "herdr"

    public var id: String
    public var name: String
    public var state: State
    public var version: String?

    public init(id: String, name: String, state: State, version: String? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.version = version
    }

    /// 舊版主機服務只回報已設定的來源,沒有版本。
    public init(_ source: AgentSourceStatus) {
        let state: State = switch source.state {
        case .available: .available
        case .notRunning: .notRunning
        case .reconnectRequired: .reconnectRequired
        case .unsupportedVersion: .unsupportedVersion
        case .unknown: .unknown
        }
        self.init(id: source.id, name: source.name, state: state)
    }
}

public struct ADEReport: Sendable, Equatable {
    public var ades: [ADEStatus]
    /// 主機回報的作業系統;不認得的值是 `nil`。
    public var system: HostOperatingSystem?
    public var hasUnrecognizedValue: Bool

    public init(ades: [ADEStatus], system: HostOperatingSystem? = nil, hasUnrecognizedValue: Bool = false) {
        self.ades = ades
        self.system = system
        self.hasUnrecognizedValue = hasUnrecognizedValue
    }
}

public protocol ADEStatusReading: Sendable {
    /// 主機服務太舊、不能查詢時回 `nil`。
    func readADEs() async throws -> ADEReport?
}
