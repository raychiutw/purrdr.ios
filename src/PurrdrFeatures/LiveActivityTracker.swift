import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 跟著合併的 Agent 列表更新即時動態與小工具(#763)。
///
/// 只在 app 在前景時跑(`scenePhase == .active`,見 `RootTabs`):列表有變就重新算,
/// 顯示中最早到期的時間到了也重算(過期的列拿掉),不靠輪詢。背景時由後台推播更新同一張即時動態。
@MainActor
public final class LiveActivityTracker {
    private let merged: MergedAgentListModel
    private let model: LiveActivityModel
    /// 設定裡「即時動態」列用的 model(#987)。
    public var activityModel: LiveActivityModel { model }
    /// 主機 id → 推播配對雜湊(沒開通知的主機沒有)。
    private let pairings: @MainActor () -> [String: String]

    public init(merged: MergedAgentListModel, model: LiveActivityModel, pairings: @escaping @MainActor () -> [String: String]) {
        self.merged = merged
        self.model = model
        self.pairings = pairings
    }

    /// 列轉成即時動態用的 Agent:只取種類、狀態、主機與使用者取的 Workspace、Tab 名稱(沒有對話標題、預覽)。Demo 主機的列略過。
    package static func agents(
        rows: [AgentRow], hostName: (HostSelection) -> String?, pairings: [String: String]
    ) -> [LiveActivityAgent] {
        rows.compactMap { row in
            guard case .host(let id) = row.host else { return nil }
            return LiveActivityAgent(row: row, hostName: hostName(row.host), pairing: pairings[id.uuidString])
        }
    }

    private func currentAgents() -> [LiveActivityAgent] {
        Self.agents(rows: merged.agentRows, hostName: { [merged] in merged.hostLabel(of: $0)?.name }, pairings: pairings())
    }

    private var task: Task<Void, Never>?

    /// 整體進入前景才跑,背景不推進(#492);由 app 以整體 `scenePhase` 驅動。
    public func drive(isActive: Bool) {
        if isActive {
            guard task == nil else { return }
            task = Task { await run() }
        } else {
            task?.cancel()
            task = nil
        }
    }

    /// 前景時的更新迴圈;被取消(進背景、離開)就結束。
    public func run() async {
        let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        var iterator = changes.makeAsyncIterator()
        while !Task.isCancelled {
            let agents = withObservationTracking { currentAgents() } onChange: { signal.yield() }
            await model.update(agents)
            let timer = model.nextEvaluation.map { date in
                Task {
                    // 被取消(下一輪開始前 `timer?.cancel()`)時 `sleep` 立刻丟錯;不能再 yield,
                    // 否則每一輪都會被上一輪取消的計時器喚醒，變成主執行緒上的無限重算(#923)。
                    do {
                        try await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow)))
                    } catch {
                        return
                    }
                    signal.yield()
                }
            }
            _ = await iterator.next()
            timer?.cancel()
        }
    }
}
