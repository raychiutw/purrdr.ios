import Observation
import PurrdrCore

/// 一台主機的每個 ADE 目前的狀態。看得到主機頁或 ADE 頁時才讀。
@MainActor
@Observable
public final class ADEStatusModel {
    public enum Content: Sendable, Equatable {
        case loading
        /// 主機服務太舊,或一次都沒讀到:照主機清單帶的狀態顯示。
        case unavailable
        case loaded([ADEStatus])

        /// 主機能查詢時以查到的為準;舊版主機服務用主機清單帶的來源狀態。
        public func ade(_ id: String, sources: [AgentSourceStatus]) -> ADEStatus? {
            if case .loaded(let ades) = self { return ades.first { $0.id == id } }
            return sources.first { $0.id == id }.map { ADEStatus($0) }
        }
    }

    public nonisolated static let interval: Duration = .seconds(5)

    public private(set) var content: Content = .loading
    /// 最近一次讀取是不是失敗了(舊版主機服務回「不能查」不算)。
    public private(set) var lastReadFailed = false
    /// 清單能不能下結論:讀到了,或主機明確不能查(舊版主機服務)。還沒讀到、只失敗過是 `false`。
    public var hasConclusion: Bool {
        switch content {
        case .loading: false
        case .unavailable: !lastReadFailed
        case .loaded: true
        }
    }
    /// 指令要給哪個系統的;不知道是 `nil`。
    public private(set) var system: HostOperatingSystem?

    private let host: any ADEStatusReading
    private let sleep: Sleep
    private let reportUnknown: @MainActor (Set<InterpretationKind>) -> Void

    public init(
        host: any ADEStatusReading, savedSystem: HostOperatingSystem? = nil, sleep: @escaping Sleep = Sleeping.task,
        reportUnknown: @escaping @MainActor (Set<InterpretationKind>) -> Void = { _ in }
    ) {
        self.host = host
        system = savedSystem
        self.sleep = sleep
        self.reportUnknown = reportUnknown
    }

    /// 畫面在前景且看得到時跑。
    public func run() async {
        while !Task.isCancelled {
            await refresh()
            guard (try? await sleep(Self.interval)) != nil else { return }
        }
    }

    /// 主機恢復連線:從沒讀成功過的那次失敗不算數,清單回到還在讀。
    public func connectionRestored() {
        setReadFailed(false)
        if content == .unavailable { show(.loading) }
    }

    public func refresh() async {
        do {
            let report = try await host.readADEs()
            setReadFailed(false)
            guard let report else { return show(.unavailable) }
            if report.hasUnrecognizedValue { reportUnknown([.adeStatus]) }
            if let system = report.system, system != self.system { self.system = system }
            show(.loaded(report.ades))
        } catch {
            guard !(error is CancellationError) else { return }
            setReadFailed(true)
            // 讀過的留著:一次讀不到不代表變了。
            if content == .loading { show(.unavailable) }
        }
    }

    private func setReadFailed(_ failed: Bool) {
        if lastReadFailed != failed { lastReadFailed = failed }
    }

    private func show(_ content: Content) {
        if self.content != content { self.content = content }
    }
}
