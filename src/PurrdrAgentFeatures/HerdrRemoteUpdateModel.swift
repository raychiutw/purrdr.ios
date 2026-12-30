import Foundation
import Observation
import PurrdrCore

/// 主機服務代為更新 herdr(#1733):HTTPS 與中繼主機。畫面要顯示的一切都從這個純值推出來。
public struct HerdrUpdateSituation: Sendable, Equatable {
    /// 使用者可以做什麼。
    public enum Action: Sendable, Equatable {
        case none
        /// 按按鈕請主機更新;`isRetry` 是失敗後再試。
        case update(isRetry: Bool)
        /// 主機不能代做:顯示原因與主機給的指令。
        case manual(HerdrUpdateMethod, command: String?)
    }

    public var check: HerdrUpdateCheck
    public var progress: HerdrUpdateProgress
    public var isReadOnly: Bool
    /// 送出後沒收到回覆,正在重讀進度確認。
    public var isUnconfirmed: Bool
    /// 重讀之後仍無法確認有沒有更新。
    public var couldNotConfirm: Bool

    public init(
        check: HerdrUpdateCheck, progress: HerdrUpdateProgress, isReadOnly: Bool, isUnconfirmed: Bool = false,
        couldNotConfirm: Bool = false
    ) {
        self.check = check
        self.progress = progress
        self.isReadOnly = isReadOnly
        self.isUnconfirmed = isUnconfirmed
        self.couldNotConfirm = couldNotConfirm
    }

    public var action: Action {
        if isReadOnly || isUnconfirmed { return .none }
        switch progress.phase {
        case .updating:
            return .none
        case .done:
            // 做完之後又出了更新的版本(重查的版本和剛才更新到的不同)才能再更新。
            guard let updated = progress.toVersion, let latest = check.latestVersion, latest != updated,
                  check.updateAvailable == true, check.installedVersion == updated
            else { return .none }
        case .failed(let failure, _, let command):
            // 只能用指令解決的,給主機的指令,不給再試。
            switch failure {
            case .packageManager: return .manual(check.method, command: command ?? check.command)
            case .permission: return .manual(.needsPermission, command: command ?? check.command)
            case .sessionsMustStop: return .manual(.sessionsMustStop, command: command ?? check.command)
            case .notInstalled: return .manual(.notInstalled, command: command)
            case .network, .verification, .timeout, .other: break
            }
        case .idle:
            break
        }
        guard check.method == .byPurrdr else {
            // 已經是那個安裝來源的最新版時,指令做不了事(要先結束 herdr 的例外)。
            let isNewest = check.updateAvailable == false && check.method != .sessionsMustStop
            return .manual(check.method, command: isNewest ? nil : check.command)
        }
        if case .failed = progress.phase { return .update(isRetry: true) }
        return check.updateAvailable == false ? .none : .update(isRetry: false)
    }

    /// 正在執行的 herdr 比磁碟上的舊:重新啟動才會換新。
    public var needsRestart: Bool {
        guard let installed = check.installedVersion.flatMap(HerdrVersion.init),
              let running = check.runningVersion.flatMap(HerdrVersion.init)
        else { return false }
        return running < installed
    }
}

@MainActor
@Observable
public final class HerdrRemoteUpdateModel {
    public enum Status: Sendable, Equatable {
        case checking
        /// 主機沒有這項能力:畫面維持原本的做法。
        case unsupported
        case loaded(HerdrUpdateSituation)
        /// 一次都沒讀到。
        case unreadable
    }

    public nonisolated static let workingInterval: Duration = .seconds(2)

    public private(set) var status: Status = .checking
    public private(set) var error: DisplayedError?
    /// 每按一次更新加一,讓畫面重跑輪詢。
    public private(set) var requestCount = 0
    /// 更新完成(或重讀後確認已更新)時呼叫。
    @ObservationIgnored public var onUpdated: (@MainActor () -> Void)?
    @ObservationIgnored private var isRequesting = false

    private let host: any HerdrUpdating
    private let sleep: Sleep
    private let reportUnknown: @MainActor (Set<InterpretationKind>) -> Void

    public init(
        host: any HerdrUpdating, sleep: @escaping Sleep = Sleeping.task,
        reportUnknown: @escaping @MainActor (Set<InterpretationKind>) -> Void = { _ in }
    ) {
        self.host = host
        self.sleep = sleep
        self.reportUnknown = reportUnknown
    }

    /// 正在更新,或還在確認結果:畫面要輪詢。
    private var isWorking: Bool {
        guard case .loaded(let situation) = status else { return false }
        return situation.isUnconfirmed || situation.progress.phase == .updating
    }

    /// 查版本與進度。送出中不讀(回覆會帶進度)。
    public func refresh() async {
        guard !isRequesting, status != .unsupported else { return }
        if await host.hostAdvertises(.herdrUpdate) == false {
            status = .unsupported
            return
        }
        let started = requestCount
        do {
            let check = try await host.herdrUpdateCheck()
            let progress = try await host.herdrUpdateStatus()
            let isReadOnly = try await host.isReadOnlyDevice()
            guard started == requestCount, !isRequesting else { return }
            error = nil
            apply(check: check, progress: progress, isReadOnly: isReadOnly)
        } catch HostServiceError.hostServiceUpdateRequired {
            status = .unsupported
        } catch {
            guard started == requestCount, !isRequesting, !(error is CancellationError) else { return }
            self.error = DisplayedError(error: error)
            if status == .checking { status = .unreadable }
        }
    }

    /// 使用者按下「更新」或「再試一次」。這是唯一會要求主機更新的地方,不自動重送。
    public func update() async {
        guard !isRequesting, case .loaded(var situation) = status, case .update = situation.action else { return }
        let before = situation
        isRequesting = true
        requestCount += 1
        situation.progress = .init(.updating, fromVersion: situation.check.installedVersion)
        situation.couldNotConfirm = false
        status = .loaded(situation)
        error = nil
        do {
            let progress = try await host.startHerdrUpdate()
            isRequesting = false
            report(progress)
            situation.progress = progress
            status = .loaded(situation)
            if progress.phase == .done { await finish() }
        } catch HostServiceError.readOnlyDevice {
            isRequesting = false
            var situation = before
            situation.isReadOnly = true
            status = .loaded(situation)
        } catch HostServiceError.hostServiceUpdateRequired {
            isRequesting = false
            status = .unsupported
        } catch {
            isRequesting = false
            // 沒收到回覆:不知道主機收到沒有,只重讀進度。
            situation.isUnconfirmed = true
            status = .loaded(situation)
            await refresh()
        }
    }

    /// 畫面在前景且看得到時跑:讀一次,更新中就繼續輪詢。
    public func run() async {
        await refresh()
        while !Task.isCancelled, isWorking {
            guard (try? await sleep(Self.workingInterval)) != nil else { return }
            await poll()
        }
    }

    /// 輪詢只問進度;版本清單要向官方查,做完才再查一次。
    private func poll() async {
        guard !isRequesting, case .loaded(var situation) = status else { return }
        let started = requestCount
        do {
            let progress = try await host.herdrUpdateStatus()
            guard started == requestCount, !isRequesting else { return }
            error = nil
            report(progress)
            if situation.isUnconfirmed {
                if progress.phase == .idle { return await refresh() }
                situation.isUnconfirmed = false
            }
            situation.progress = progress
            status = .loaded(situation)
            if progress.phase != .updating { await finish() }
        } catch {
            guard started == requestCount, !(error is CancellationError) else { return }
            self.error = DisplayedError(error: error)
        }
    }

    /// 做完(成功或失敗):版本跟著重查。
    private func finish() async {
        guard case .loaded(var situation) = status else { return }
        if let check = try? await host.herdrUpdateCheck(), case .loaded(let current) = status {
            situation = current
            situation.check = check
            status = .loaded(situation)
        }
        if situation.progress.phase == .done { onUpdated?() }
    }

    private func apply(check: HerdrUpdateCheck, progress: HerdrUpdateProgress, isReadOnly: Bool) {
        report(progress)
        if check.method == .unknown || check.method == .unrecognized { reportUnknown([.herdrUpdate]) }
        let previous: HerdrUpdateSituation? = if case .loaded(let situation) = status { situation } else { nil }
        var situation = HerdrUpdateSituation(
            check: check, progress: progress, isReadOnly: isReadOnly || previous?.isReadOnly == true,
            couldNotConfirm: previous?.couldNotConfirm ?? false)
        var finished = false
        if let previous, previous.isUnconfirmed {
            if progress.phase == .idle {
                // 主機服務重新啟動過:以版本判斷有沒有更新成功。
                if let installed = check.installedVersion, installed != previous.check.installedVersion {
                    situation.progress = .init(.done, fromVersion: previous.check.installedVersion, toVersion: installed)
                    finished = true
                } else {
                    situation.couldNotConfirm = true
                }
            } else {
                finished = progress.phase == .done
            }
        } else if let previous, progress.phase == .idle {
            // 「還沒執行就知道做不到」只在那次回應裡說,之後讀到 idle 不蓋掉結果。
            switch previous.progress.phase {
            case .done, .failed: situation.progress = previous.progress
            case .idle, .updating: break
            }
        }
        status = .loaded(situation)
        if finished { onUpdated?() }
    }

    private func report(_ progress: HerdrUpdateProgress) {
        if progress.hasUnrecognizedValue { reportUnknown([.herdrUpdate]) }
    }
}
