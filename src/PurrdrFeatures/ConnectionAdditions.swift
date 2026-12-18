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

public enum ConnectionAdditionMode: Equatable, Sendable {
    case adding
    case settingUpAgain(ConnectionID)
    case pairingAgain(ConnectionID)

    public var replacedConnection: ConnectionID? {
        switch self {
        case .adding: nil
        case .settingUpAgain(let id), .pairingAgain(let id): id
        }
    }
}

public enum ConnectionAdditionFailure: Equatable, Sendable {
    case relay(RelayPairingProblem)
    case connection(DisplayedError)
}

@MainActor
package protocol ConnectionAdditionAdapter: AnyObject {
    var phase: ConnectionAdditionPhase { get }
    var approvalID: String? { get }
    func end()
}

@MainActor
@Observable
public final class ConnectionAddition: Identifiable {
    public let hostID: UUID
    public let method: HostConfiguration.ConnectionMethod
    public let mode: ConnectionAdditionMode
    @ObservationIgnored private let adapter: any ConnectionAdditionAdapter
    private var isCancelled = false

    init(
        hostID: UUID, method: HostConfiguration.ConnectionMethod, mode: ConnectionAdditionMode, adapter: any ConnectionAdditionAdapter
    ) {
        self.hostID = hostID
        self.method = method
        self.mode = mode
        self.adapter = adapter
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public var phase: ConnectionAdditionPhase { isCancelled ? .cancelled : adapter.phase }

    public var approvalID: String? { adapter.approvalID }

    public var relaySetup: RelaySetupModel? { (adapter as? RelayConnectionAddition)?.setup }

    public var sshForm: HostEditorModel? { (adapter as? SSHConnectionAddition)?.form }

    public var httpsForm: HostEditorModel? { (adapter as? HTTPSConnectionAddition)?.form }

    @discardableResult
    public func save() -> HostConfiguration? {
        guard !phase.isEnded, let form = adapter as? any FormConnectionAddition else { return nil }
        return form.save()
    }

    var interruptionTask: InterruptionTask { InterruptionTask("connectionAddition.\(hostID.uuidString)") }

    var holdsInterruptions: Bool {
        switch phase {
        case .settingUp, .connecting, .waitingForApproval, .saving: true
        case .completed, .failed, .cancelled: false
        }
    }

    public func cancel() {
        guard !phase.isEnded else { return }
        adapter.end()
        isCancelled = true
    }
}

@MainActor
@Observable
public final class ConnectionAdditions {
    package typealias MakeAdapter = @MainActor (
        HostConfiguration.ConnectionMethod, ConnectionAdditionMode, HostConfiguration
    ) -> (any ConnectionAdditionAdapter)?

    @ObservationIgnored private let makeAdapter: MakeAdapter
    private var additions: [UUID: ConnectionAddition] = [:]
    private var held: [UUID: [String: ConnectionAddition]] = [:]

    package init(makeAdapter: @escaping MakeAdapter) {
        self.makeAdapter = makeAdapter
    }

    public func begin(
        _ method: HostConfiguration.ConnectionMethod, on host: HostConfiguration, mode: ConnectionAdditionMode = .adding
    ) -> ConnectionAddition? {
        if let current = inProgress(for: host.id) { return current }
        guard let adapter = makeAdapter(method, mode, host) else { return nil }
        let addition = ConnectionAddition(hostID: host.id, method: method, mode: mode, adapter: adapter)
        additions[host.id] = addition
        return addition
    }

    public func inProgress(for hostID: UUID) -> ConnectionAddition? {
        guard let addition = additions[hostID], !addition.phase.isEnded else { return nil }
        return addition
    }

    package var interruptionTasks: Set<InterruptionTask> {
        Set(additions.values.filter(\.holdsInterruptions).map(\.interruptionTask))
    }

    public func arrived(_ request: DeviceApprovalRequest, onHost hostID: UUID) {
        guard let addition = inProgress(for: hostID), addition.phase.holdsApprovalRequests else { return }
        held[hostID, default: [:]][request.id] = addition
    }

    public func claims(_ request: DeviceApprovalRequest, onHost hostID: UUID) -> Bool {
        if let own = additions[hostID]?.approvalID, own == request.id { return true }
        guard let holder = held[hostID]?[request.id] else { return false }
        guard let own = holder.approvalID else { return true }
        return own == request.id
    }

    public func approvalClaims(forHost hostID: UUID) -> DeviceApprovalClaims {
        DeviceApprovalClaims(
            arrived: { [weak self] in self?.arrived($0, onHost: hostID) },
            claims: { [weak self] in self?.claims($0, onHost: hostID) ?? false })
    }

    public func hostRemoved(_ id: UUID) {
        additions.removeValue(forKey: id)?.cancel()
        held.removeValue(forKey: id)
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

    package var approvalID: String? { setup.pairing.approvalID }

    package func end() {
        setup.finish()
    }
}

@MainActor
protocol FormConnectionAddition: ConnectionAdditionAdapter {
    func save() -> HostConfiguration?
}

@MainActor
package final class SSHConnectionAddition: FormConnectionAddition {
    let form: HostEditorModel
    private let onSaved: @MainActor (HostConfiguration) -> Void
    private var saved = false

    package init(form: HostEditorModel, onSaved: @escaping @MainActor (HostConfiguration) -> Void) {
        self.form = form
        self.onSaved = onSaved
        form.keepsPairingWhenClosed = true
    }

    package var phase: ConnectionAdditionPhase {
        if saved { return .completed }
        switch form.phase {
        case .testing, .updating: return .connecting
        case .failed(let error): return .failed(.connection(error))
        default: return .settingUp
        }
    }

    func save() -> HostConfiguration? {
        guard let host = form.save() else { return nil }
        saved = true
        onSaved(host)
        return host
    }

    package var approvalID: String? { nil }

    package func end() {
        form.cancelTest()
        form.discardUnsavedPairing()
    }
}

@MainActor
package final class HTTPSConnectionAddition: FormConnectionAddition {
    let form: HostEditorModel
    private let onSaved: @MainActor (HostConfiguration) -> Void
    private var saved = false

    package init(form: HostEditorModel, onSaved: @escaping @MainActor (HostConfiguration) -> Void) {
        self.form = form
        self.onSaved = onSaved
        form.keepsPairingWhenClosed = true
    }

    package var phase: ConnectionAdditionPhase {
        if saved { return .completed }
        switch form.phase {
        case .testing, .updating: return .connecting
        case .awaitingApproval(let code): return .waitingForApproval(verificationCode: code ?? "", expiresAt: nil)
        case .failed(let error): return .failed(.connection(error))
        default: return .settingUp
        }
    }

    package var approvalID: String? { form.approvalID }

    func save() -> HostConfiguration? {
        guard let host = form.save() else { return nil }
        saved = true
        onSaved(host)
        return host
    }

    package var approvalID: String? { nil }

    package func end() {
        form.cancelTest()
        form.discardUnsavedPairing()
    }
}
