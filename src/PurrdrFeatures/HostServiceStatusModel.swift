import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 主機頁(ⓘ)的主機服務區塊(#290):版本、有沒有新版、自動更新與上次結果;立即更新後等重新連線，
/// 以 `welcome` 的版本判斷成功或已退回。
@MainActor
@Observable
public final class HostServiceStatusModel {
    /// 區塊的內容。
    public enum Content: Equatable, Sendable {
        case loading
        case loaded(HostServiceUpdateStatus)
        /// 比 app 要求的最低版本舊、其他功能不能用,但可以從 app 更新(只有檢查與更新,不能改設定)。
        case outdated(HostServiceUpdateStatus)
        /// 主機服務太舊，還不能從 app 管理，要到主機上更新(`installedVersion` 是 `welcome` 回報的版本)。
        case needsNewerHostService(installedVersion: String?)
        /// 主機上沒有主機服務(SSH 主機:要代裝,A1)。
        case notInstalled
        /// 跑的不是安裝好的主機服務。
        case notInstalledCopy
        /// 讀不到(說明文字)。
        case failed(DisplayedError)

        /// 讀到的更新狀態:看得到版本、可以更新的兩種情形。
        var updateStatus: HostServiceUpdateStatus? {
            switch self {
            case .loaded(let status), .outdated(let status): status
            case .loading, .needsNewerHostService, .notInstalled, .notInstalledCopy, .failed: nil
            }
        }
    }

    /// 立即更新的進度與結果。
    public enum UpdatePhase: Equatable, Sendable {
        case idle
        /// 送出更新請求中。
        case starting
        /// 主機服務正在更新並重啟，等它重新連線。
        case waitingForRestart(to: String)
        case succeeded(version: String)
        /// 新版起不來，主機已換回 `runningVersion`。
        case rolledBack(version: String, runningVersion: String)
        case upToDate(version: String)
        /// 時間內沒等到新版本，也沒看到退回。
        case unconfirmed(to: String)
        case failed(DisplayedError)

        /// 結束狀態的回饋已經過時(只在主機有可更新的版本時才問):
        /// - 成功、已是最新:所指的是已安裝版本,最新版不同就過時。
        /// - 已退回、無法確認:所指的是更新目標,可能仍是最新版,所以不由 model 清掉,畫面在結果列旁並列更新按鈕(#1231)。
        /// - 失敗:沒有版本,有新版就清掉(含 `setChannel` 內的重讀)。
        func isStale(latest: String?) -> Bool {
            switch self {
            case .idle, .starting, .waitingForRestart, .rolledBack, .unconfirmed: false
            case .succeeded(let version), .upToDate(let version): version != latest
            case .failed: true
            }
        }

        public var isBusy: Bool {
            switch self {
            case .starting, .waitingForRestart: true
            default: false
            }
        }
    }

    /// 主機頁顯示的更新頻道列(#883)。
    public struct ChannelRow: Equatable, Sendable {
        public var current: HostUpdateChannel
        /// 可做的切換(依 app 環境與目前頻道,`HostChannelOffer`);沒有就不顯示按鈕。
        public var action: HostChannelOffer.Action?
        /// 唯讀裝置、切換中或更新中時停用。
        public var isEnabled: Bool

        public init(current: HostUpdateChannel, action: HostChannelOffer.Action?, isEnabled: Bool) {
            self.current = current
            self.action = action
            self.isEnabled = isEnabled
        }
    }

    public private(set) var content: Content = .loading
    public private(set) var update: UpdatePhase = .idle
    /// 唯讀裝置不能更新、不能改自動更新。
    public private(set) var isReadOnly = false
    public private(set) var isChangingAutoUpdate = false
    /// 改自動更新失敗的說明。
    public private(set) var autoUpdateError: DisplayedError?
    /// 讀不到是因為這支裝置的權杖被主機撤銷或不認得(SSH 主機可由畫面「重新連線」重新配對,B2)。
    public private(set) var needsRepairing = false

    /// 主機宣告了 `update_channel`(沒有就不顯示頻道,舊版主機不用版本判斷)。
    private var supportsChannel = false
    public private(set) var isChangingChannel = false
    /// 切換頻道失敗的說明。
    public private(set) var channelError: DisplayedError?

    private let connection: any HostConnection & HostServiceManaging
    private let appEnvironment: AppEnvironment
    private let sleep: Sleep
    private let restartPollInterval: Duration
    private let restartLimit: Duration
    private let onUpdated: @MainActor (String) async -> Void

    /// - Parameters:
    ///   - restartPollInterval: 立即更新後多久試一次重新連線。
    ///   - restartLimit: 最多等多久(下載、核對、重啟與退回都在這段時間內)。
    ///   - onUpdated: 確認更新成功、已重新連線後呼叫(帶新版本),讓這台主機的其他畫面恢復使用。
    public init(
        connection: any HostConnection & HostServiceManaging, appEnvironment: AppEnvironment = .production, sleep: @escaping Sleep = Sleeping.task,
        restartPollInterval: Duration = .seconds(3), restartLimit: Duration = .seconds(180),
        onUpdated: @escaping @MainActor (String) async -> Void = { _ in }
    ) {
        self.connection = connection
        self.appEnvironment = appEnvironment
        self.sleep = sleep
        self.restartPollInterval = restartPollInterval
        self.restartLimit = restartLimit
        self.onUpdated = onUpdated
    }

    /// 頻道列:主機宣告 `update_channel` 且回報了頻道才有;舊版主機是 `nil`。
    public var channelRow: ChannelRow? {
        guard supportsChannel, case .loaded(let status) = content, let channel = status.channel else { return nil }
        return ChannelRow(
            current: channel, action: HostChannelOffer.action(current: channel, app: appEnvironment),
            isEnabled: !isReadOnly && !update.isBusy && !isChangingChannel && !isChangingAutoUpdate)
    }

    public var canChangeSettings: Bool {
        guard case .loaded = content else { return false }
        return acceptsWrites
    }

    private var acceptsWrites: Bool { !isReadOnly && !update.isBusy && !isChangingAutoUpdate }

    /// 低於最低版本的主機也能更新(不能改設定)。
    public var canUpdate: Bool {
        guard acceptsWrites, let status = content.updateStatus else { return false }
        return status.updateAvailable
    }

    /// 太舊、又不能在這頁按更新(版本太舊、讀不到最新版或這支裝置唯讀):只能照手動步驟,頁面直接展開它。
    public var needsManualUpdate: Bool {
        switch content {
        case .needsNewerHostService: true
        case .outdated(let status): isReadOnly || !status.updateAvailable
        case .loading, .loaded, .notInstalled, .notInstalledCopy, .failed: false
        }
    }

    /// 讀狀態(畫面出現、下拉重新整理)。結束狀態的回饋(成功、已退回…)遇到比它更新的版本就退場,
    /// 換回更新按鈕(#1231);進行中的階段不動。
    public func refresh() async {
        await reload()
        if let status = content.updateStatus, status.updateAvailable, update.isStale(latest: status.latestVersion) {
            update = .idle
        }
    }

    /// 只重讀狀態、不處理更新階段(`updateNow` 收尾用:剛得到的結果要保留)。
    private func reload() async {
        isReadOnly = (try? await connection.isReadOnlyDevice()) ?? false
        needsRepairing = false
        do {
            let status = try await connection.hostServiceUpdateStatus()
            let features = try? await connection.hostServiceFeatures()
            supportsChannel = features?.contains("update_channel") == true
            // 看正在跑的版本(握手回報),與其他功能的檢查一致。
            let running = (try? await connection.hostServiceVersion()) ?? status.installedVersion
            if !HostServiceRequirement.isSatisfied(by: running) {
                content = .outdated(status)
            // 版本夠新但握手沒有必要能力(聊天通道):與聊天一致,顯示需要更新主機服務。
            } else if HostServiceRequirement.lacksRequiredCapability(features: features) {
                content = .needsNewerHostService(installedVersion: status.installedVersion)
            } else {
                content = .loaded(status)
            }
        } catch {
            content = Self.content(for: error)
            needsRepairing = (error as? HostServiceError)?.requiresPairing ?? false
        }
        // 無法確認的更新：重讀時主機已是新版就算成功。
        if case .unconfirmed(let target) = update, content.updateStatus?.installedVersion == target {
            update = .succeeded(version: target)
            await onUpdated(target)
        }
    }

    /// 立即更新：等主機服務重啟後重新連線，以 `welcome` 的版本確認;版本沒變且狀態出現這次的退回就是已退回。
    public func updateNow() async {
        guard canUpdate, let before = content.updateStatus else { return }
        update = .starting
        let target: String
        do {
            switch try await connection.updateHostService() {
            case .upToDate(let version):
                update = .upToDate(version: version)
                await reload()
                return
            case .started(_, let to):
                target = to
            }
        } catch {
            update = .failed(Self.updateMessage(for: error))
            return
        }
        update = .waitingForRestart(to: target)
        update = await waitForRestart(to: target, previousAttempt: before.lastUpdate)
        let confirmed = update == .succeeded(version: target)
        await reload()
        if confirmed { await onUpdated(target) }
    }

    /// 開關自動更新;畫面顯示主機回報的值。
    public func setAutoUpdate(_ enabled: Bool) async {
        guard canChangeSettings, case .loaded(var status) = content, status.autoUpdate != enabled else { return }
        isChangingAutoUpdate = true
        autoUpdateError = nil
        defer { isChangingAutoUpdate = false }
        do {
            status.autoUpdate = try await connection.setHostServiceAutoUpdate(enabled)
            content = .loaded(status)
        } catch {
            autoUpdateError = Self.updateMessage(for: error)
        }
    }

    /// 切換更新頻道(畫面已確認過);成功後重讀狀態,最新版本與可更新依新頻道算。
    public func setChannel(_ channel: HostUpdateChannel) async {
        guard let row = channelRow, row.isEnabled, row.current != channel else { return }
        isChangingChannel = true
        channelError = nil
        defer { isChangingChannel = false }
        do {
            _ = try await connection.setHostServiceChannel(channel)
            await refresh()
        } catch {
            channelError = Self.updateMessage(for: error)
        }
    }

    private func waitForRestart(to target: String, previousAttempt: HostServiceLastUpdate?) async -> UpdatePhase {
        var waited = Duration.zero
        while waited < restartLimit {
            do {
                try await sleep(restartPollInterval)
            } catch {
                return .unconfirmed(to: target)
            }
            waited += restartPollInterval
            guard let version = try? await connection.reconnectForHostServiceVersion() else { continue }
            if version == target { return .succeeded(version: target) }
            // 重啟前的舊連線也回舊版本：要看到這次更新留下的退回紀錄才算退回。
            if let status = try? await connection.hostServiceUpdateStatus(), status.rolledBack == target,
                status.lastUpdate != previousAttempt
            {
                return .rolledBack(version: target, runningVersion: version)
            }
        }
        return .unconfirmed(to: target)
    }

    private static func content(for error: any Error) -> Content {
        switch error {
        case HostServiceError.hostServiceUpdateRequired(_, let installedVersion):
            .needsNewerHostService(installedVersion: installedVersion)
        case HostServiceBridgeError.notInstalled:
            .notInstalled
        case HostServiceBridgeError.updateRequired:
            .needsNewerHostService(installedVersion: nil)
        case HostServiceManagementError.notInstalledCopy:
            .notInstalledCopy
        default:
            .failed(DisplayedError(error: error))
        }
    }

    private static func updateMessage(for error: any Error) -> DisplayedError {
        DisplayedError(updateText(for: error), error: error)
    }

    private static func updateText(for error: any Error) -> String {
        switch error {
        case HostServiceManagementError.updateInProgress:
            String(localized: "An update of the host service is already in progress.")
        case HostServiceManagementError.updateFailed:
            String(localized: "The host couldn’t start the update. Make sure it’s online, then try again.")
        case HostServiceManagementError.notInstalledCopy:
            String(localized: "This host service isn’t the installed copy, so it can’t be managed from Purrdr.")
        default:
            HostErrorText.message(for: error)
        }
    }
}
