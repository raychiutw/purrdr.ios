import Foundation
import Observation
import PurrdrCore

/// 主按鈕要做什麼(「幫我安裝」或「幫我啟動」)。
public enum HerdrSetupAction: Sendable, Equatable {
    case install
    case start
}

/// 不給按鈕、直接顯示指令的原因。
public enum HerdrSetupManualReason: Sendable, Equatable {
    case hostServiceOutdated
    case readOnly
    /// 主機自己也判斷不了目前狀態:`herdr.setup` 不會安裝,按了沒有用。
    case undetermined
}

/// herdr 還沒準備好時,畫面給使用者什麼。
public enum HerdrSetupGuide: Sendable, Equatable {
    case offer(HerdrSetupAction)
    case working(HerdrSetupAction)
    case failed(HerdrSetupFailure, detail: String?, canRetry: Bool)
    case manual(HerdrSetupManualReason)

    public static func resolve(_ reason: HerdrUnreadiness, support: HerdrSetupSupport, activity: HerdrSetupActivity) -> Self {
        switch activity {
        case .installing: return .working(.install)
        case .starting: return .working(.start)
        case .failed(let failure, let detail):
            return .failed(failure, detail: detail, canRetry: support.canSetUp && !support.isReadOnly)
        case .idle:
            if !support.canSetUp { return .manual(.hostServiceOutdated) }
            if support.isReadOnly { return .manual(.readOnly) }
            switch reason {
            case .notInstalled: return .offer(.install)
            case .notRunning: return .offer(.start)
            case .undetermined: return .manual(.undetermined)
            }
        }
    }
}

/// 在主機上自己做時要執行的指令,一步一條。
public struct HerdrSetupCommand: Sendable, Equatable {
    public enum Step: Sendable, Equatable {
        case install
        /// 剛裝好的指令在原本的視窗可能找不到(#1580)。
        case openNewWindow
        case start
    }

    public var step: Step
    /// 要貼上的指令;只是動作的步驟是 `nil`。
    public var text: String?

    public static func commands(for reason: HerdrUnreadiness, system: HostOperatingSystem) -> [Self] {
        let start = Self(step: .start, text: HerdrInstallCommand.start)
        if reason == .notRunning { return [start] }
        return [Self(step: .install, text: HerdrInstallCommand.install(on: system)), Self(step: .openNewWindow, text: nil), start]
    }
}

/// 協助準備 herdr(#1580):每台主機一份,新增主機引導與主機頁共用。
///
/// 安裝與啟動的工作在主機上跑,這裡只送出請求與看進度:離開畫面不中止,回來 `run()` 就接上。
@MainActor
@Observable
public final class HerdrSetupModel {
    public enum Status: Sendable, Equatable {
        case checking
        case notReady(HerdrUnreadiness, HerdrSetupGuide)
        /// `suggestsAgent`:主機上一個 Agent 都沒有,建議下一步(不代裝)。
        case ready(suggestsAgent: Bool)
    }

    public nonisolated static let workingInterval: Duration = .seconds(2)
    public nonisolated static let idleInterval: Duration = .seconds(5)

    public private(set) var status: Status = .checking
    /// 最近一次讀取或送出失敗的說明。
    public private(set) var error: DisplayedError?
    /// 主機沒回報作業系統時使用者自己選的。
    public var chosenSystem: HostOperatingSystem?
    /// 從還沒好變成就緒時呼叫一次(引導自動往下一步)。
    @ObservationIgnored public var onReady: (@MainActor () -> Void)?

    private var hostSystem: HostOperatingSystem?
    private let savedSystem: HostOperatingSystem?
    @ObservationIgnored private var support: HerdrSetupSupport?
    @ObservationIgnored private var isRequesting = false
    /// 每次按下遞增:按下之前發出的讀取結果丟掉。
    @ObservationIgnored private var generation = 0
    private let host: any HerdrSetupHosting
    private let installedAgents: @Sendable () async -> Set<AgentID>?
    private let sleep: Sleep
    private let reportUnknown: @MainActor (Set<InterpretationKind>) -> Void

    /// - Parameter installedAgents: 主機上偵測到的 Agent;讀不到回 `nil`。
    public init(
        host: any HerdrSetupHosting, savedSystem: HostOperatingSystem? = nil,
        installedAgents: @escaping @Sendable () async -> Set<AgentID>?, sleep: @escaping Sleep = Sleeping.task,
        reportUnknown: @escaping @MainActor (Set<InterpretationKind>) -> Void = { _ in }
    ) {
        self.host = host
        self.savedSystem = savedSystem
        self.installedAgents = installedAgents
        self.sleep = sleep
        self.reportUnknown = reportUnknown
    }

    public var showsCommands: Bool {
        switch status {
        case .notReady(_, .failed), .notReady(_, .manual): true
        default: false
        }
    }

    /// 指令是給哪個系統的。
    public var commandSystem: HostOperatingSystem? { hostSystem ?? savedSystem ?? chosenSystem }

    public var needsSystemChoice: Bool { showsCommands && hostSystem == nil && savedSystem == nil }

    public var commands: [HerdrSetupCommand] {
        guard showsCommands, case .notReady(let reason, _) = status,
              let system = commandSystem
        else { return [] }
        return HerdrSetupCommand.commands(for: reason, system: system)
    }

    /// 畫面在前景且看得到時跑;就緒後結束。
    public func run() async {
        while !Task.isCancelled {
            await refresh()
            if case .ready = status { return }
            let interval = if case .notReady(_, .working) = status { Self.workingInterval } else { Self.idleInterval }
            guard (try? await sleep(interval)) != nil else { return }
        }
    }

    public func refresh() async {
        let started = generation
        do {
            let support = try await host.herdrSetupSupport()
            let report = try await host.herdrSetupStatus()
            guard started == generation, !isRequesting else { return }
            error = nil
            await apply(report, support: support)
        } catch {
            guard started == generation, !isRequesting, !(error is CancellationError) else { return }
            self.error = DisplayedError(error: error)
        }
    }

    /// 使用者按下「幫我安裝」「幫我啟動」或「再試一次」。其他狀態下不做事。
    public func setUp() async {
        guard let support, case .notReady(let reason, let guide) = status else { return }
        switch guide {
        case .offer, .failed(_, _, canRetry: true): break
        case .working, .failed, .manual: return
        }
        generation += 1
        isRequesting = true
        defer { isRequesting = false }
        error = nil
        status = .notReady(reason, .working(reason == .notInstalled ? .install : .start))
        do {
            await apply(try await host.startHerdrSetup(), support: support)
        } catch {
            var support = support
            switch error {
            case HostServiceError.readOnlyDevice: support.isReadOnly = true
            case HostServiceError.hostServiceUpdateRequired: support.canSetUp = false
            default: self.error = DisplayedError(error: error)
            }
            self.support = support
            status = .notReady(reason, .resolve(reason, support: support, activity: .idle))
        }
    }

    private func apply(_ report: HerdrSetupReport, support: HerdrSetupSupport) async {
        self.support = support
        hostSystem = support.system
        if support.hasUnrecognizedValue || report.hasUnrecognizedValue { reportUnknown([.herdrSetup]) }
        switch report.state {
        case .notReady(let reason, let activity):
            status = .notReady(reason, .resolve(reason, support: support, activity: activity))
        case .ready:
            if case .ready = status { return }
            let agents = await installedAgents()
            // 偵測期間另一次讀取可能已經先就緒。
            if case .ready = status { return }
            status = .ready(suggestsAgent: agents?.isEmpty == true)
            onReady?()
        }
    }
}
