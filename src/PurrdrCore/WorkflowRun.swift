import Foundation

/// Workflow 裡的一個 agent。
public struct WorkflowAgent: Sendable, Equatable, Hashable, Identifiable {
    public var id: String { agentID ?? label }
    public var agentID: String?
    public var label: String
    public var model: String?
    public var state: DelegationStatus
    public var durationMs: Int?
    public var tokens: Int?
    public var toolCalls: Int?
    /// 目前在做什麼(`lastToolName lastToolSummary`)。
    public var activity: String?
    public var resultPreview: String?
    public var error: String?

    public init(agentID: String?, label: String, model: String? = nil, state: DelegationStatus, durationMs: Int? = nil, tokens: Int? = nil,
                toolCalls: Int? = nil, activity: String? = nil, resultPreview: String? = nil, error: String? = nil) {
        self.agentID = agentID
        self.label = label
        self.model = model
        self.state = state
        self.durationMs = durationMs
        self.tokens = tokens
        self.toolCalls = toolCalls
        self.activity = activity
        self.resultPreview = resultPreview
        self.error = error
    }
}

public struct WorkflowPhase: Sendable, Equatable, Hashable, Identifiable {
    public var id: String { title }
    public var title: String
    public var detail: String?
    public var agents: [WorkflowAgent]

    public init(title: String, detail: String? = nil, agents: [WorkflowAgent] = []) {
        self.title = title
        self.detail = detail
        self.agents = agents
    }
}

/// Workflow 的進度(行為規格 §4.6):由主機服務解析 run 檔或 journal 後交給 app。
public struct WorkflowRun: Sendable, Equatable, Hashable {
    public var name: String?
    public var summary: String?
    public var isRunning: Bool
    public var phases: [WorkflowPhase]
    public var logs: [String]
    public var durationMs: Int?
    public var agentCount: Int?
    public var totalTokens: Int?

    public init(name: String? = nil, summary: String? = nil, isRunning: Bool, phases: [WorkflowPhase] = [], logs: [String] = [],
                durationMs: Int? = nil, agentCount: Int? = nil, totalTokens: Int? = nil) {
        self.name = name
        self.summary = summary
        self.isRunning = isRunning
        self.phases = phases
        self.logs = logs
        self.durationMs = durationMs
        self.agentCount = agentCount
        self.totalTokens = totalTokens
    }

    public var agents: [WorkflowAgent] { phases.flatMap(\.agents) }
    public var completedAgents: Int { agents.count { $0.state == .completed } }

    /// 主機服務(`transcript.workflow_run`)解析好的 run。
    public init(_ host: HostServiceProtocol.WorkflowRun) {
        self.init(
            name: host.name, summary: host.summary, isRunning: host.isRunning,
            phases: host.phases.map { phase in
                WorkflowPhase(title: phase.title, detail: phase.detail, agents: phase.agents.map { WorkflowAgent($0) })
            },
            logs: host.logs, durationMs: host.durationMs, agentCount: host.agentCount, totalTokens: host.totalTokens)
    }
}

extension WorkflowAgent {
    /// 主機服務解析好的 agent;不認得的狀態當作執行中。
    public init(_ host: HostServiceProtocol.WorkflowAgent) {
        self.init(
            agentID: host.agentId, label: host.label, model: host.model, state: DelegationStatus(host.state), durationMs: host.durationMs,
            tokens: host.tokens, toolCalls: host.toolCalls, activity: host.activity, resultPreview: host.resultPreview, error: host.error)
    }
}

extension DelegationStatus {
    init(_ host: HostServiceProtocol.WorkflowAgentState) {
        switch host {
        case .completed: self = .completed
        case .failed: self = .failed
        case .running, .unrecognized: self = .running
        }
    }
}

/// 讀 workflow 進度的結果。
public enum WorkflowRead: Sendable, Equatable {
    /// checksum 與上次相同：沒有傳內容。
    case unchanged
    /// 主機解析好的進度。
    case run(checksum: String, run: WorkflowRun)
    /// 認不得(主機不猜)或沒有主機可解析(SSH 直連):原文，畫面顯示可展開的文字。
    case unrecognized(checksum: String, content: String)

    /// 主機的 `transcript.workflow_run.result`;checksum 與已知的相同視為沒變。
    ///
    /// - Throws: `.changed`(checksum 變了卻沒有 run 也沒有 content)。
    public init(_ result: HostServiceProtocol.TranscriptWorkflowRunResult, knownChecksum: String?) throws {
        if result.checksum == knownChecksum {
            self = .unchanged
        } else if let run = result.run {
            self = .run(checksum: result.checksum, run: WorkflowRun(run))
        } else if let content = result.content {
            self = .unrecognized(checksum: result.checksum, content: content)
        } else {
            throw TranscriptReadError.changed
        }
    }
}

extension TranscriptReader {
    /// 讀 workflow 進度(R-W03):run 檔只在結束時寫，所以有 run 檔讀 run 檔，否則讀 journal。
    /// 先比對 checksum,與 `knownChecksum` 相同就不傳內容。
    ///
    /// - Throws: `.absent`(兩個都還沒有)、`.invalidReference`(id 或資料夾不安全，不執行指令)。
    public func readWorkflow(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> WorkflowRead {
        guard ClaudeTranscript.isSafeDelegationID(runID), ClaudeTranscript.isValidFolder(sessionFolder) else {
            throw TranscriptReadError.invalidReference
        }
        return try await connection.readWorkflow(sessionFolder: sessionFolder, runID: runID, knownChecksum: knownChecksum)
    }

}

extension TranscriptWireReader {
    /// `readWorkflow` 的腳本輸出實作。
    package func workflow(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> WorkflowRead {
        let output = try await run(.readWorkflow(sessionFolder: sessionFolder, runID: runID, knownChecksum: knownChecksum ?? ""))
        guard let newline = output.stdout.firstIndex(of: 0x0A) else { throw TranscriptReadError.changed }
        let checksum = String(decoding: output.stdout[..<newline], as: UTF8.self)
        if checksum == knownChecksum { return .unchanged }
        let content = output.stdout[output.stdout.index(after: newline)...]
        guard checksum.hasPrefix("run ") || checksum.hasPrefix("journal ") else { throw TranscriptReadError.changed }
        return .unrecognized(checksum: checksum, content: String(decoding: content, as: UTF8.self))
    }
}

