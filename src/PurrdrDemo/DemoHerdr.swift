import PurrdrCore

/// Demo 主機的 herdr 準備狀態(`herdr.setup*`,#1580):每讀一次進度就往前一步,不靠時間。
struct DemoHerdr {
    private(set) var readiness: HostServiceProtocol.HerdrReadiness = .ready
    private(set) var phase: HostServiceProtocol.HerdrSetupPhase = .idle
    private var failsNextAttempt = false
    /// 這個情境的 herdr 太舊(#1733):`nil` 是一般版本。
    private(set) var outdated: Outdated?
    private(set) var updatePhase: HostServiceProtocol.HerdrUpdatePhase = .idle

    struct Outdated {
        /// 主機能代為更新;`false` 是由 Homebrew 安裝、只能在主機上自己更新。
        var byPurrdr: Bool
    }

    static let oldVersion = "0.9.3"
    static let newVersion = "0.9.6"
    static let currentVersion = "0.9.5"

    /// 正在執行的版本;更新只換掉執行檔,執行中的要重新啟動才會換。
    var runningVersion: String { outdated == nil ? Self.currentVersion : Self.oldVersion }
    var installedVersion: String {
        outdated == nil ? Self.currentVersion : updatePhase == .done ? Self.newVersion : Self.oldVersion
    }

    mutating func startUpdate() {
        guard updatePhase != .done else { return }
        updatePhase = .updating
    }

    /// 每讀一次進度就做完,不靠時間。
    mutating func advanceUpdate() {
        if updatePhase == .updating { updatePhase = .done }
    }

    init(scenario: DemoHost.Scenario) {
        switch scenario {
        case .herdrMissing: readiness = .notInstalled
        case .herdrSetupFails:
            readiness = .notInstalled
            failsNextAttempt = true
        case .herdrOutdated: outdated = .init(byPurrdr: true)
        case .herdrOutdatedByPackageManager: outdated = .init(byPurrdr: false)
        default: break
        }
    }

    var failure: HostServiceProtocol.HerdrSetupFailure? { phase == .failed ? .network : nil }
    var detail: String? { phase == .failed ? "curl: (6) Could not resolve host: herdr.dev" : nil }

    mutating func setUp() {
        guard readiness != .ready, phase != .installing, phase != .starting else { return }
        phase = readiness == .notInstalled ? .installing : .starting
    }

    mutating func advance() {
        switch phase {
        case .installing where failsNextAttempt:
            failsNextAttempt = false
            phase = .failed
        case .installing:
            readiness = .notRunning
            phase = .starting
        case .starting:
            readiness = .ready
            phase = .done
        default: break
        }
    }
}
