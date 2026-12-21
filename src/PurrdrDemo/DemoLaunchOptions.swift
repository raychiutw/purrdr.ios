import Foundation
import PurrdrCore

/// Demo 主機的新增聊天資料:整台主機的舊 session 與模型、推理強度的清單(內容自己寫,記憶體)。
enum DemoLaunchOptions {
    static func sessions(requestID: String, cwd: String?) -> HostServiceProtocol.SessionsListResult {
        let all: [HostServiceProtocol.HistorySession] = [
            .init(id: "demo-session-claude-notes", modified: "2026-12-20T09:30:00Z", summary: "Tidy the monthly budget notes", agentKind: .claude, cwd: "/Users/demo/notes"),
            .init(id: "demo-session-codex-garden", modified: "2026-12-19T14:00:00Z", summary: "Sketch a watering schedule", agentKind: .codex, cwd: "/Users/demo/garden"),
            .init(id: "demo-session-claude-garden", modified: "2026-12-18T08:15:00Z", summary: "List the plants to buy this spring", agentKind: .claude, cwd: "/Users/demo/garden"),
        ]
        return .init(requestId: requestID, sessions: all.filter { cwd == nil || $0.cwd == cwd })
    }

    static func options(requestID: String, kind: String) -> HostServiceProtocol.AgentLaunchOptionsResult {
        let efforts: [HostServiceProtocol.LaunchEffort] = [
            .init(value: "low", display: "Low"), .init(value: "medium", display: "Medium"), .init(value: "high", display: "High", badge: "Slower"),
        ]
        let agent = AgentID(herdrName: kind)
        if agent == .claude {
            return .init(
                requestId: requestID, kind: kind, support: "supported",
                models: [
                    .init(value: "opus", display: "Opus", defaultEffort: "medium", effortOptions: efforts),
                    .init(value: "haiku", display: "Haiku", defaultEffort: nil, effortOptions: []),
                ],
                defaultModel: "opus", resume: .init(model: true, effort: true), effortMayBeIgnored: true)
        }
        if agent == .agy {
            return .init(
                requestId: requestID, kind: kind, support: "supported",
                models: [.init(value: "gemini", display: "Gemini", defaultEffort: nil, effortOptions: [])],
                defaultModel: "gemini", resume: .init(model: false, effort: false), effortMayBeIgnored: false)
        }
        if agent == .codex {
            return .init(
                requestId: requestID, kind: kind, support: "supported",
                models: [.init(value: "gpt-codex", display: "GPT Codex", defaultEffort: "medium", effortOptions: efforts)],
                defaultModel: "gpt-codex", resume: .init(model: true, effort: true), effortMayBeIgnored: false)
        }
        return .init(requestId: requestID, kind: kind, support: "unsupported", models: [], resume: .init(model: false, effort: false), effortMayBeIgnored: false)
    }
}
