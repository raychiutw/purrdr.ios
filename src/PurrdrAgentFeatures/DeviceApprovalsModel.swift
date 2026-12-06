import Foundation
import Observation
import PurrdrCore

/// 一台主機的新裝置核准(核准端)畫面 model(#904):訂閱主機服務推來的待核准裝置、決定這支裝置能不能核准、送出核准或拒絕。
///
/// 驗證碼只顯示在新裝置上,不會送到這裡:核准的人要把新裝置畫面上的 6 位數輸入進來,由主機核對。
@MainActor
@Observable
public final class DeviceApprovalsModel {
    public enum Availability: Sendable, Equatable {
        case canAnswer
        case offline
        /// 唯讀裝置不能核准或拒絕。
        case readOnly
        /// 主機服務沒宣告 `device_approval`。
        case unsupported
    }

    public enum AnswerOutcome: Sendable, Equatable {
        case approved
        case denied
        /// 驗證碼不是 6 位數字:什麼都沒送出。
        case invalidCode
        /// 驗證碼不對:請求仍在等,可再輸入(猜錯太多次主機會作廢)。
        case codeMismatch
        /// 送出時請求已結束(別處先處理、作廢或猜錯太多次)。
        case closed
        /// 這支裝置現在不能答:什麼都沒送出。
        case blocked(Availability)
        case failed
    }

    public private(set) var pending: [DeviceApprovalRequest] = []
    public private(set) var features: [String]?
    public private(set) var isReadOnly = false
    public private(set) var isOnline = true
    /// 訂閱成立、第一份清單已套用。
    public private(set) var isLive = false

    @ObservationIgnored private let host: any DeviceApprovalHosting
    @ObservationIgnored private var isRunning = false

    public init(host: any DeviceApprovalHosting) {
        self.host = host
    }

    public var availability: Availability {
        guard features?.contains(DeviceApprovalFeature.name) == true else { return .unsupported }
        if !isOnline { return .offline }
        return isReadOnly ? .readOnly : .canAnswer
    }

    /// 現在這支裝置能處理的請求(唯讀、不支援時沒有)。
    public var actionable: [DeviceApprovalRequest] {
        availability == .canAnswer ? pending : []
    }

    /// 知道不會訂閱(唯讀或不支援):等待者不必再等清單。
    public var isSettledWithoutSubscription: Bool {
        features != nil && (availability == .unsupported || availability == .readOnly)
    }

    /// 載入能力與唯讀,訂閱並套用推送,直到串流結束。
    public func observe() async {
        _ = await observeOnce()
    }

    /// 一直觀察;串流中斷或連不上就等一下再試(間隔加倍,上限 30 秒)。唯讀、主機服務不支援就不再試。同一個 model 只跑一份。
    public func run(sleep: @escaping Sleep = Sleeping.task) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        var delay = Duration.seconds(1)
        while !Task.isCancelled {
            let wasLive = await observeOnce()
            if Task.isCancelled || isSettledWithoutSubscription { return }
            delay = wasLive ? .seconds(1) : min(delay * 2, .seconds(30))
            do { try await sleep(delay) } catch { return }
        }
    }

    /// 核准(要帶新裝置畫面上的 6 位數驗證碼)或拒絕。
    public func answer(id: String, approve: Bool, code: String?) async -> AnswerOutcome {
        let current = availability
        guard current == .canAnswer else { return .blocked(current) }
        guard pending.contains(where: { $0.id == id }) else { return .closed }
        let trimmed = code?.trimmingCharacters(in: .whitespaces) ?? ""
        if approve, !DeviceApprovalFeature.isValidCode(trimmed) { return .invalidCode }
        do {
            let outcome = try await host.answerDeviceApproval(id: id, approve: approve, verificationCode: approve ? trimmed : nil)
            pending.removeAll { $0.id == id }
            return outcome == .approved ? .approved : .denied
        } catch DeviceApprovalError.codeMismatch {
            return .codeMismatch
        } catch DeviceApprovalError.closed {
            pending.removeAll { $0.id == id }
            return .closed
        } catch HostServiceError.readOnlyDevice {
            isReadOnly = true
            return .blocked(.readOnly)
        } catch {
            return .failed
        }
    }

    private func observeOnce() async -> Bool {
        var wasLive = false
        do {
            let hostFeatures = try await host.hostFeatures()
            features = hostFeatures
            isReadOnly = try await host.isReadOnlyDevice()
            guard hostFeatures.contains(DeviceApprovalFeature.name), !isReadOnly else { return false }
            let updates = try await host.subscribeToDeviceApprovals()
            isOnline = true
            for try await update in updates {
                apply(update)
                if case .snapshot = update {
                    isLive = true
                    wasLive = true
                }
            }
        } catch {
            if error is CancellationError { return wasLive }
        }
        if !Task.isCancelled {
            isOnline = false
            isLive = false
        }
        return wasLive
    }

    private func apply(_ update: DeviceApprovalUpdate) {
        switch update {
        case .snapshot(let requests):
            pending = requests
        case .opened(let request):
            // 重送時以識別碼去重。
            if !pending.contains(where: { $0.id == request.id }) { pending.append(request) }
        case .closed(let id, _):
            pending.removeAll { $0.id == id }
        }
    }
}
