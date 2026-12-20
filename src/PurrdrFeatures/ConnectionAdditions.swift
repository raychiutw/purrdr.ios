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
    var approvalIDs: Set<String> { get }
    var issuesApprovalRequests: Bool { get }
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

    var approvalIDs: Set<String> { adapter.approvalIDs }

    var holdsApprovalRequests: Bool { adapter.issuesApprovalRequests && phase.holdsApprovalRequests }

    public var relaySetup: RelaySetupModel? { (adapter as? RelayConnectionAddition)?.setup }

    public var sshForm: HostEditorModel? { formAddition.flatMap { $0.issuesApprovalRequests ? nil : $0.form } }

    public var httpsForm: HostEditorModel? { formAddition.flatMap { $0.issuesApprovalRequests ? $0.form : nil } }

    private var formAddition: FormConnectionAddition? { adapter as? FormConnectionAddition }

    @discardableResult
    public func save() -> HostConfiguration? {
        guard !phase.isEnded, let formAddition else { return nil }
        return formAddition.save()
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
    private var additions: [UUID: [ConnectionAddition]] = [:]
    private var held: [UUID: [String: ConnectionAddition]] = [:]

    package init(makeAdapter: @escaping MakeAdapter) {
        self.makeAdapter = makeAdapter
    }

    public func begin(
        _ method: HostConfiguration.ConnectionMethod, on host: HostConfiguration, mode: ConnectionAdditionMode = .adding
    ) -> ConnectionAddition? {
        let current = inProgress(for: host.id)
        if let current, !Self.givesWay(current, to: method) { return current }
        guard let adapter = makeAdapter(method, mode, host) else { return nil }
        current?.cancel()
        let addition = ConnectionAddition(hostID: host.id, method: method, mode: mode, adapter: adapter)
        additions[host.id, default: []].append(addition)
        return addition
    }

    private static func givesWay(_ current: ConnectionAddition, to method: HostConfiguration.ConnectionMethod) -> Bool {
        guard case .failed = current.phase else { return false }
        return current.method != method
    }

    public func inProgress(for hostID: UUID) -> ConnectionAddition? {
        guard let addition = additions[hostID]?.last, !addition.phase.isEnded else { return nil }
        return addition
    }

    package var interruptionTasks: Set<InterruptionTask> {
        Set(additions.values.compactMap(\.last).filter(\.holdsInterruptions).map(\.interruptionTask))
    }

    public func arrived(_ request: DeviceApprovalRequest, onHost hostID: UUID) {
        guard let addition = inProgress(for: hostID), addition.holdsApprovalRequests else { return }
        held[hostID, default: [:]][request.id] = addition
    }

    public func claims(_ request: DeviceApprovalRequest, onHost hostID: UUID) -> Bool {
        if additions[hostID, default: []].contains(where: { $0.approvalIDs.contains(request.id) }) { return true }
        guard let holder = held[hostID]?[request.id], holder.holdsApprovalRequests else { return false }
        return holder.approvalID == nil
    }

    public func approvalClaims(forHost hostID: UUID) -> DeviceApprovalClaims {
        DeviceApprovalClaims(
            arrived: { [weak self] in self?.arrived($0, onHost: hostID) },
            claims: { [weak self] in self?.claims($0, onHost: hostID) ?? false })
    }

    /// 刪掉一組連線方式:綁在那一組的進行中流程(換服務、重新配對)一起結束,畫面上的續接列隨之消失。
    /// 新增(`.adding`)不綁任何既有那一組,不受影響。
    public func connectionRemoved(_ connection: ConnectionID, onHost hostID: UUID) {
        additions[hostID]?.filter { $0.mode.replacedConnection == connection }.forEach { $0.cancel() }
    }

    public func hostRemoved(_ id: UUID) {
        additions.removeValue(forKey: id)?.forEach { $0.cancel() }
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

    package var approvalIDs: Set<String> { setup.pairing.approvalIDs }

    package var issuesApprovalRequests: Bool { true }

    package func end() {
        setup.finish()
    }
}

@MainActor
@Observable
package final class FormConnectionAddition: ConnectionAdditionAdapter {
    let form: HostEditorModel
    @ObservationIgnored private let onSaved: @MainActor (HostConfiguration) -> Void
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

    func save() -> HostConfiguration? {
        guard let host = form.save() else { return nil }
        saved = true
        onSaved(host)
        return host
    }

    package var approvalID: String? { form.approvalID }

    package var approvalIDs: Set<String> { form.approvalIDs }

    package var issuesApprovalRequests: Bool { form.connectionMethod?.usesHostService ?? false }

    package func end() {
        form.cancelTest()
        form.discardUnsavedPairing()
    }
}
