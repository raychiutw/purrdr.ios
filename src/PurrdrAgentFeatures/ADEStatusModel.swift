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

    public func refresh() async {
        do {
            guard let report = try await host.readADEs() else { return show(.unavailable) }
            if report.hasUnrecognizedValue { reportUnknown([.adeStatus]) }
            if let system = report.system, system != self.system { self.system = system }
            show(.loaded(report.ades))
        } catch {
            // 讀過的留著:一次讀不到不代表變了。
            if content == .loading, !(error is CancellationError) { show(.unavailable) }
        }
    }

    private func show(_ content: Content) {
        if self.content != content { self.content = content }
    }
}
