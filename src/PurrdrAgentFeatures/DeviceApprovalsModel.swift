import Foundation
import Observation
import PurrdrCore

public struct DeviceApprovalClaims {
    public let arrived: @MainActor (DeviceApprovalRequest) -> Void
    public let claims: @MainActor (DeviceApprovalRequest) -> Bool

    public init(
        arrived: @escaping @MainActor (DeviceApprovalRequest) -> Void, claims: @escaping @MainActor (DeviceApprovalRequest) -> Bool
    ) {
        self.arrived = arrived
        self.claims = claims
    }

    public static var none: DeviceApprovalClaims { DeviceApprovalClaims(arrived: { _ in }, claims: { _ in false }) }
}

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
        /// 這筆請求已有一次答覆在送出(連點):什麼都沒送出,以第一次的結果為準(#1065)。
        case inProgress
        /// 答覆可能已經寫出、沒收到回覆(`HostRequestOutcomeUnknown`):不自動重送,以主機的清單為準。
        case unconfirmed
        case failed
    }

    /// 請求被結束時要告訴核准的人的說明(畫面顯示後呼叫 `dismissEndedNotice()`)。
    public enum EndedNotice: Sendable, Equatable {
        /// 驗證碼輸入錯太多次,主機把這筆作廢、新裝置被擋下。
        case tooManyWrongCodes(deviceName: String)
        /// 送出時請求已經結束(別處先處理或時間到)。
        case alreadyEnded
    }

    public private(set) var pending: [DeviceApprovalRequest] = []
    public private(set) var endedNotice: EndedNotice?
    /// 主機宣告的能力(`hostAdvertises`,讀不到的保留舊值)。
    public private(set) var capabilities = AdvertisedCapabilities()
    public var advertised: Bool? { capabilities[.deviceApproval] }
    public private(set) var isReadOnly = false
    /// 唯讀與否已經讀到(讀失敗或還在讀都不算):點通知開核准畫面前必須為真(#1016)。
    public private(set) var readOnlyKnown = false
    public private(set) var isOnline = true
    /// 訂閱成立、第一份清單已套用。
    public private(set) var isLive = false

    @ObservationIgnored private let host: any DeviceApprovalHosting
    @ObservationIgnored private let claims: DeviceApprovalClaims
    @ObservationIgnored private var arrivedIDs: Set<String> = []
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored package private(set) var refreshing: Task<Void, Never>?
    /// 正在送出答覆的請求(#1065):連點時第二次不再送,否則第二次會走到 `.closed` 而誤報「已結束」。
    private var inFlight: Set<String> = []
    /// 答覆可能已經寫出、沒收到回覆的請求。
    private var unconfirmed: Set<String> = []
    /// 輸入過錯誤驗證碼的請求:之後被主機作廢,就是「錯太多次」。
    @ObservationIgnored private var mismatched: Set<String> = []

    public init(host: any DeviceApprovalHosting, claims: DeviceApprovalClaims = .none) {
        self.host = host
        self.claims = claims
    }

    public func isUnconfirmed(_ id: String) -> Bool { unconfirmed.contains(id) }

    /// 使用者收起核准畫面:解除「無法確認」。編輯輸入不走這裡,請求存不存在只看主機與使用者的關閉。
    public func dismissUnconfirmed(_ id: String) { unconfirmed.remove(id) }

    public var availability: Availability {
        guard advertised == true else { return .unsupported }
        if !isOnline { return .offline }
        return isReadOnly ? .readOnly : .canAnswer
    }

    /// 點新裝置核准通知時能不能開核准畫面(#1016):能力與唯讀都讀完、而且這支裝置能核准;還沒讀完(未知)、唯讀、不支援一律不能。
    public var canOpenFromNotification: Bool {
        readOnlyKnown && !isReadOnly && advertised != nil && (availability == .canAnswer || availability == .offline)
    }

    /// 現在這支裝置能處理的請求(唯讀、不支援時沒有)。
    public var actionable: [DeviceApprovalRequest] {
        switch availability {
        case .canAnswer: pending.filter { !claims.claims($0) }
        // 正在送出、或結果不明的那一筆,斷線時留在畫面上說明。
        case .offline: pending.filter { (inFlight.contains($0.id) || unconfirmed.contains($0.id)) && !claims.claims($0) }
        case .readOnly, .unsupported: []
        }
    }

    /// 知道不會訂閱(唯讀或不支援):等待者不必再等清單。
    public var isSettledWithoutSubscription: Bool {
        advertised != nil && (availability == .unsupported || availability == .readOnly)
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

    /// 核准:要帶新裝置畫面上的 6 位數驗證碼。
    public func approve(id: String, code: String) async -> AnswerOutcome {
        let current = availability
        guard current == .canAnswer else { return .blocked(current) }
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        guard DeviceApprovalFeature.isValidCode(trimmed) else { return .invalidCode }
        return await send(id: id, approve: true, code: trimmed)
    }

    /// 拒絕(不需要驗證碼)。
    public func deny(id: String) async -> AnswerOutcome {
        let current = availability
        guard current == .canAnswer else { return .blocked(current) }
        return await send(id: id, approve: false, code: nil)
    }

    public func dismissEndedNotice() { endedNotice = nil }

    private func send(id: String, approve: Bool, code: String?) async -> AnswerOutcome {
        guard pending.contains(where: { $0.id == id }) else { return .closed }
        guard inFlight.insert(id).inserted else { return .inProgress }
        defer { inFlight.remove(id) }
        unconfirmed.remove(id)
        do {
            let outcome = try await host.answerDeviceApproval(id: id, approve: approve, verificationCode: code)
            remove(id)
            return outcome == .approved ? .approved : .denied
        } catch DeviceApprovalError.codeMismatch {
            mismatched.insert(id)
            return .codeMismatch
        } catch DeviceApprovalError.closed {
            endedNotice = mismatched.contains(id)
                ? .tooManyWrongCodes(deviceName: name(of: id))
                : .alreadyEnded
            remove(id)
            return .closed
        } catch HostServiceError.readOnlyDevice {
            isReadOnly = true
            return .blocked(.readOnly)
        } catch is HostRequestOutcomeUnknown {
            // 主機的結束通知可能已經先到,那就沒有什麼不明的了。
            if pending.contains(where: { $0.id == id }) {
                unconfirmed.insert(id)
                refreshing = Task { await self.refreshUnconfirmed() }
            }
            return .unconfirmed
        } catch {
            return .failed
        }
    }

    /// 向主機要一次最新清單(逾時但沒斷線時不會重新訂閱)。只讀一次;讀不到就等下次訂閱的清單。
    private func refreshUnconfirmed() async {
        guard let latest = try? await host.pendingDeviceApprovals() else { return }
        settleUnconfirmed(pending: latest)
    }

    /// 主機最新清單解除不明狀態:不在等的收掉,說這個請求已經結束(分不出是答到了還是時間到);仍在等的可以再答。
    private func settleUnconfirmed(pending latest: [DeviceApprovalRequest]) {
        let gone = unconfirmed.subtracting(latest.map(\.id))
        unconfirmed.removeAll()
        guard !gone.isEmpty else { return }
        endedNotice = .alreadyEnded
        gone.forEach(remove)
    }

    private func name(of id: String) -> String {
        pending.first { $0.id == id }?.deviceName ?? ""
    }

    private func remove(_ id: String) {
        pending.removeAll { $0.id == id }
        mismatched.remove(id)
        unconfirmed.remove(id)
    }

    private func observeOnce() async -> Bool {
        var wasLive = false
        do {
            capabilities = await capabilities.reading([.deviceApproval], from: host.hostAdvertises)
            isReadOnly = try await host.isReadOnlyDevice()
            readOnlyKnown = true
            guard advertised == true, !isReadOnly else { return false }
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

    private func noteArrival(_ request: DeviceApprovalRequest) {
        if arrivedIDs.insert(request.id).inserted { claims.arrived(request) }
    }

    private func apply(_ update: DeviceApprovalUpdate) {
        switch update {
        case .snapshot(let requests):
            requests.forEach(noteArrival)
            settleUnconfirmed(pending: requests)
            pending = requests
        case .opened(let request):
            noteArrival(request)
            // 重送時以識別碼去重。
            if !pending.contains(where: { $0.id == request.id }) { pending.append(request) }
        case .closed(let id, let outcome):
            // 輸入錯過驗證碼、最後被拒絕:是猜錯太多次被主機作廢。
            if outcome == .denied, mismatched.contains(id) {
                endedNotice = .tooManyWrongCodes(deviceName: name(of: id))
            }
            remove(id)
        }
    }
}
