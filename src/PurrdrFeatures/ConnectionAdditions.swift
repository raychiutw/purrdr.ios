import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

public enum ConnectionAdditionPhase: Equatable, Sendable {
    case settingUp
    case connecting
    case waitingForApproval(verificationCode: String, expiresAt: Date?)
    case saving
    case completed
    case failed(ConnectionAdditionFailure)
    case cancelled

    public var isEnded: Bool {
        switch self {
        case .completed, .cancelled: true
        default: false
        }
    }

    var holdsApprovalRequests: Bool {
        switch self {
        case .connecting, .waitingForApproval, .saving: true
        default: false
        }
    }
}

public enum ConnectionAdditionFailure: Equatable, Sendable {
    case relay(RelayPairingProblem)
}

@MainActor
package protocol ConnectionAdditionAdapter: AnyObject {
    var phase: ConnectionAdditionPhase { get }
    func end()
}

@MainActor
@Observable
public final class ConnectionAddition: Identifiable {
    public let hostID: UUID
    public let method: HostConfiguration.ConnectionMethod
    @ObservationIgnored private let adapter: any ConnectionAdditionAdapter
    private var isCancelled = false

    init(hostID: UUID, method: HostConfiguration.ConnectionMethod, adapter: any ConnectionAdditionAdapter) {
        self.hostID = hostID
        self.method = method
        self.adapter = adapter
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public var phase: ConnectionAdditionPhase { isCancelled ? .cancelled : adapter.phase }

    public var relaySetup: RelaySetupModel? { (adapter as? RelayConnectionAddition)?.setup }

    public func cancel() {
        guard !phase.isEnded else { return }
        adapter.end()
        isCancelled = true
    }
}

@MainActor
@Observable
public final class ConnectionAdditions {
    package typealias MakeAdapter = @MainActor (HostConfiguration.ConnectionMethod, HostConfiguration) -> (any ConnectionAdditionAdapter)?

    @ObservationIgnored private let makeAdapter: MakeAdapter
    private var additions: [UUID: ConnectionAddition] = [:]
    private var claimed: [UUID: Set<String>] = [:]

    package init(makeAdapter: @escaping MakeAdapter) {
        self.makeAdapter = makeAdapter
    }

    public func begin(_ method: HostConfiguration.ConnectionMethod, on host: HostConfiguration) -> ConnectionAddition? {
        if let current = inProgress(for: host.id) { return current }
        guard let adapter = makeAdapter(method, host) else { return nil }
        let addition = ConnectionAddition(hostID: host.id, method: method, adapter: adapter)
        additions[host.id] = addition
        return addition
    }

    public func inProgress(for hostID: UUID) -> ConnectionAddition? {
        guard let addition = additions[hostID], !addition.phase.isEnded else { return nil }
        return addition
    }

    public func arrived(_ request: DeviceApprovalRequest, onHost hostID: UUID) {
        guard let phase = inProgress(for: hostID)?.phase, phase.holdsApprovalRequests else { return }
        claimed[hostID, default: []].insert(request.id)
    }

    public func claims(_ request: DeviceApprovalRequest, onHost hostID: UUID) -> Bool {
        claimed[hostID]?.contains(request.id) == true
    }

    public func approvalClaims(forHost hostID: UUID) -> DeviceApprovalClaims {
        DeviceApprovalClaims(
            arrived: { [weak self] in self?.arrived($0, onHost: hostID) },
            claims: { [weak self] in self?.claims($0, onHost: hostID) ?? false })
    }

    public func hostRemoved(_ id: UUID) {
        additions.removeValue(forKey: id)?.cancel()
        claimed.removeValue(forKey: id)
    }
}

@MainActor
package final class RelayConnectionAddition: ConnectionAdditionAdapter {
    let setup: RelaySetupModel

    package init(setup: RelaySetupModel) {
        self.setup = setup
    }

    package var phase: ConnectionAdditionPhase {
        guard setup.step == .scanning else { return .settingUp }
        switch setup.pairing.phase {
        case .idle, .confirmingIdentityChange: return .settingUp
        case .connecting: return .connecting
        case .pending(let code, let expiresAt): return .waitingForApproval(verificationCode: code, expiresAt: expiresAt)
        case .approved: return .completed
        case .problem(let problem): return .failed(.relay(problem))
        }
    }

    package func end() {
        setup.finish()
    }
}
