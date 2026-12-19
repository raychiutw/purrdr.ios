import Foundation
import PurrdrCore

/// 把主機判讀為 unknown 的類別記進診斷(spec #1401)。一個聊天一個實例:同一次對話同一類別只記一次;
/// 只記類別與 Agent 種類,不記任何內容。
@MainActor
package final class UnknownInterpretationReporter {
    private var reported: Set<InterpretationKind> = []

    package init() {}

    package func note(_ messages: [TranscriptMessage], agent: String?, to events: DiagnosticEvents?) {
        record(UnknownInterpretation.kinds(in: messages), agent: agent, to: events)
    }

    package func note(_ controls: ReportedAgentControls, agent: String?, to events: DiagnosticEvents?) {
        record(UnknownInterpretation.kinds(in: controls), agent: agent, to: events)
    }

    package func note(_ permission: HostServiceProtocol.PermissionContent, agent: String?, to events: DiagnosticEvents?) {
        record(UnknownInterpretation.kinds(in: permission), agent: agent, to: events)
    }

    package func note(_ state: ReportedScreenState, agent: String?, to events: DiagnosticEvents?) {
        record(UnknownInterpretation.kinds(in: state), agent: agent, to: events)
    }

    private func record(_ kinds: Set<InterpretationKind>, agent: String?, to events: DiagnosticEvents?) {
        for kind in kinds.subtracting(reported).sorted(by: { $0.rawValue < $1.rawValue }) {
            reported.insert(kind)
            events?.record(.interpretationUnknown(kind: kind.rawValue, agent: agent ?? "unknown"))
        }
    }

    /// 已經算好的類別(啟用 Agent 的狀態,沒有 Agent 種類可記)。
    package func note(kinds: Set<InterpretationKind>, to events: DiagnosticEvents?) {
        record(kinds, agent: nil, to: events)
    }

    package func note(requests: [HostServiceProtocol.AgentRequest], agent: String?, to events: DiagnosticEvents?) {
        record(UnknownInterpretation.kinds(in: requests), agent: agent, to: events)
    }

    package func note(_ kinds: Set<InterpretationKind>, agent: String?, to events: DiagnosticEvents?) {
        record(kinds, agent: agent, to: events)
    }

    package func note(closing reason: TerminalCloseReason, agent: String?, to events: DiagnosticEvents?) {
        record(UnknownInterpretation.kinds(closing: reason), agent: agent, to: events)
    }

    package func note(failure reason: TerminalFailureReason, agent: String?, to events: DiagnosticEvents?) {
        record(UnknownInterpretation.kinds(failure: reason), agent: agent, to: events)
    }
}
