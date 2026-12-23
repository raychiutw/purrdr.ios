import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 主機頁(ⓘ)「已配對裝置」區塊的 model(#291):列出連線配對的裝置，清除別支裝置的授權前先確認。
///
/// 唯讀裝置只能看;這支裝置不在這裡撤銷，那列導到移除主機(移除時以 POST /v1/revoke 撤銷自己的權杖)。
@MainActor
@Observable
public final class PairedDevicesModel {
    public enum State: Equatable {
        case loading
        case loaded([PairedDeviceRecord])
        case failed(DisplayedError)
    }

    public struct Confirmation: Equatable {
        public enum Origin: Equatable {
            case row
            case selection
        }

        public let devices: [PairedDeviceRecord]
        public let origin: Origin

        package init(devices: [PairedDeviceRecord], origin: Origin) {
            self.devices = devices
            self.origin = origin
        }

        public var includesConnectedDevice: Bool { devices.contains(where: \.isConnected) }
    }

    public struct Failure: Equatable, Identifiable {
        public let device: PairedDeviceRecord
        public let error: DisplayedError

        public var id: String { device.id }
    }

    /// 清到一半連不上:`ids` 是沒清掉的,只說明一次。
    public struct Interruption: Equatable {
        public let ids: Set<String>
        public let error: DisplayedError
    }

    public private(set) var state: State = .loading
    /// 這支裝置配對成唯讀。
    public private(set) var isReadOnly = false
    public private(set) var confirmation: Confirmation?
    public private(set) var revokingIDs: Set<String> = []
    public private(set) var failures: [Failure] = []
    public private(set) var interruption: Interruption?
    public private(set) var isChoosing = false
    public private(set) var selection: Set<String> = []

    /// 等使用者確認要從這支裝置移除主機的那一列(「這支裝置」)。
    public private(set) var confirmingHostRemoval: PairedDeviceRecord?
    /// 確認對話框標題用的主機名稱。
    public let hostName: String

    private let host: any PairedDevicesManaging
    @ObservationIgnored private var revocations = 0
    private let possibleOrphan: @MainActor () -> Bool
    private let acknowledgeOrphan: @MainActor () -> Void
    private let removeHost: (@MainActor () -> Void)?

    /// - Parameter removeHost: 開移除主機的確認(主機清單的流程);`nil` 時「這支裝置」那列沒有動作。
    /// - Parameter possibleOrphan: 合併主機後沒能撤銷被併入主機的配對(#887):清單可能多一筆沒人用的,提示使用者自己撤銷。
    /// - Parameter acknowledgeOrphan: 使用者撤銷了任何一筆之後呼叫,提示不再顯示。
    public init(
        host: any PairedDevicesManaging, hostName: String = "", removeHost: (@MainActor () -> Void)? = nil,
        possibleOrphan: @escaping @MainActor () -> Bool = { false }, acknowledgeOrphan: @escaping @MainActor () -> Void = {}
    ) {
        self.host = host
        self.possibleOrphan = possibleOrphan
        self.acknowledgeOrphan = acknowledgeOrphan
        self.hostName = hostName
        self.removeHost = removeHost
    }

    /// 要不要顯示「可能有一筆舊的配對」的提示。
    public var hasPossibleOrphan: Bool { possibleOrphan() }

    /// 「這支裝置」那列可以移除主機(唯讀裝置也可以)。
    public func canRemoveHost(from device: PairedDeviceRecord) -> Bool {
        device.isCurrentDevice && removeHost != nil
    }

    /// 先問(確認對話框掛在那一列上,#625);確認才進移除主機的流程。
    public func requestHostRemoval(from device: PairedDeviceRecord) {
        guard canRemoveHost(from: device) else { return }
        confirmingHostRemoval = device
    }

    public func cancelHostRemoval() {
        confirmingHostRemoval = nil
    }

    public func confirmHostRemoval() {
        guard confirmingHostRemoval != nil else { return }
        confirmingHostRemoval = nil
        removeHost?()
    }

    public var devices: [PairedDeviceRecord] {
        if case .loaded(let devices) = state { devices } else { [] }
    }

    public var needsUpdateForLastConnection: Bool {
        !devices.isEmpty && devices.allSatisfy { $0.lastConnection == .unknown }
    }

    public var isRevoking: Bool { !revokingIDs.isEmpty }

    public var offersClearing: Bool { devices.contains(where: isRevocable) }

    public func load() async {
        let started = revocations
        do {
            let latest = try await fetch()
            guard started == revocations, !isRevoking else { return }
            apply(latest)
        } catch {
            guard started == revocations, !isRevoking else { return }
            state = .failed(DisplayedError(error: error))
        }
    }

    public func canRevoke(_ device: PairedDeviceRecord) -> Bool {
        isRevocable(device) && !isRevoking
    }

    public func requestRevocation(of device: PairedDeviceRecord) {
        guard canRevoke(device) else { return }
        failures = []
        interruption = nil
        confirmation = Confirmation(devices: [device], origin: .row)
    }

    public func beginChoosing() {
        guard offersClearing, !isRevoking else { return }
        failures = []
        interruption = nil
        selection = []
        isChoosing = true
    }

    public func endChoosing() {
        isChoosing = false
        selection = []
        if confirmation?.origin == .selection { confirmation = nil }
    }

    public func toggle(_ device: PairedDeviceRecord) {
        guard isChoosing, canRevoke(device) else { return }
        selection.formSymmetricDifference([device.id])
    }

    public func requestRevocationOfSelection() {
        let chosen = devices.filter { selection.contains($0.id) && canRevoke($0) }
        guard isChoosing, !chosen.isEmpty else { return }
        confirmation = Confirmation(devices: chosen, origin: .selection)
    }

    public func cancelRevocation() {
        confirmation = nil
    }

    @discardableResult
    public func acceptRevocation() -> Task<Void, Never>? {
        guard let accepted = confirmation, !isRevoking else { return nil }
        confirmation = nil
        failures = []
        interruption = nil
        revokingIDs = Set(accepted.devices.map(\.id))
        return Task { await revoke(accepted.devices) }
    }

    /// 主機回覆「這一支不行」才接著清下一支;其他錯誤(連不上、逾時、權杖失效…)後面的也不會成功,
    /// 再送只是每支各等一次逾時。
    private static func isRejection(_ error: any Error) -> Bool {
        switch error {
        case HostServiceError.deviceUnknown, HostServiceError.unexpectedResponse, HerdrError.herdr: true
        default: false
        }
    }

    private func revoke(_ targets: [PairedDeviceRecord]) async {
        var failed: [Failure] = []
        var stopped: Interruption?
        var isStopped = false
        for (index, device) in targets.enumerated() {
            do {
                try await host.revokePairedDevice(device.id)
            } catch {
                let reason = DisplayedError(error: error).text
                isStopped = !Self.isRejection(error)
                let remaining = targets[index...]
                if isStopped, remaining.count > 1 {
                    stopped = Interruption(
                        ids: Set(remaining.map(\.id)),
                        error: DisplayedError(String(localized: "\(remaining.count) authorizations weren’t cleared: \(reason)"), error: error))
                } else {
                    failed.append(Failure(
                        device: device, error: DisplayedError(String(localized: "“\(device.name)” wasn’t cleared: \(reason)"), error: error)))
                }
                if isStopped { break }
            }
        }
        let failedIDs = Set(failed.map(\.id)).union(stopped?.ids ?? [])
        let cleared = Set(targets.map(\.id)).subtracting(failedIDs)
        if !cleared.isEmpty { acknowledgeOrphan() }
        revocations += 1
        failures = failed
        interruption = stopped
        selection = isChoosing ? failedIDs : []
        if case .loaded(let current) = state { apply((isReadOnly, current.filter { !cleared.contains($0.id) })) }
        let round = revocations
        if !isStopped, let latest = try? await fetch(), round == revocations { apply(latest) }
        revokingIDs = []
        if (failures.isEmpty && interruption == nil) || isReadOnly { endChoosing() }
    }

    private func fetch() async throws -> (isReadOnly: Bool, devices: [PairedDeviceRecord]) {
        (try await host.isReadOnlyDevice(), try await host.pairedDevices())
    }

    private func apply(_ latest: (isReadOnly: Bool, devices: [PairedDeviceRecord])) {
        isReadOnly = latest.isReadOnly
        state = .loaded(Self.sorted(latest.devices))
        let listed = Set(latest.devices.map(\.id))
        failures.removeAll { !listed.contains($0.id) }
        if interruption?.ids.isDisjoint(with: listed) == true { interruption = nil }
        selection = selection.filter { id in latest.devices.contains { $0.id == id && isRevocable($0) } }
    }

    private static func sorted(_ devices: [PairedDeviceRecord]) -> [PairedDeviceRecord] {
        func rank(_ device: PairedDeviceRecord) -> (Int, Date) {
            if device.isCurrentDevice { return (3, .distantPast) }
            if device.isConnected { return (2, .distantPast) }
            if case .at(let date) = device.lastConnection { return (1, date) }
            return (0, .distantPast)
        }
        return devices.enumerated().sorted { lhs, rhs in
            let (left, right) = (rank(lhs.element), rank(rhs.element))
            return left == right ? lhs.offset < rhs.offset : left > right
        }.map(\.element)
    }

    private func isRevocable(_ device: PairedDeviceRecord) -> Bool {
        !isReadOnly && !device.isCurrentDevice
    }
}
