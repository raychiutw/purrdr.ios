import PurrdrCore

/// Demo 主機的 herdr 準備狀態(`herdr.setup*`,#1580):每讀一次進度就往前一步,不靠時間。
struct DemoHerdr {
    private(set) var readiness: HostServiceProtocol.HerdrReadiness = .ready
    private(set) var phase: HostServiceProtocol.HerdrSetupPhase = .idle
    private var failsNextAttempt = false

    init(scenario: DemoHost.Scenario) {
        switch scenario {
        case .herdrMissing: readiness = .notInstalled
        case .herdrSetupFails:
            readiness = .notInstalled
            failsNextAttempt = true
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
