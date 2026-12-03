import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing
@testable import PurrdrSSH

/// Agent 設定檔對話紀錄組的契約測試(#439、ADR-0013):對目錄裡每一份方言跑同一組檢查——位置規則登記、
/// Agent 種類對應到方言。逐行解析由主機服務做(ADR-0024),解析的一致性由 `ConversationSharedCasesTests` 與主機端的共用案例保證。
@Suite("Agent 設定檔：對話紀錄方言契約")
struct TranscriptDialectContractTests {
    @Test("每份方言的位置規則都登記在全部位置規則裡")
    func locatorsAreRegisteredForEveryHostDialect() {
        let known = TranscriptLocator.all
        for dialect in TranscriptDialect.all {
            for locator in [dialect.locator, dialect.reportedPathLocator].compactMap({ $0 }) {
                #expect(known.contains(locator), "\(dialect.name) 的 \(locator.name) 沒有登記")
            }
        }
        #expect(Set(known.map(\.name)).count == known.count, "位置規則名稱重複")
    }

    @Test("Agent 種類 → 方言:別名統一、認不得的沒有對話紀錄、只有設定檔接受路徑的才收路徑參照")
    func catalogMapsKindsToDialects() throws {
        for (kind, dialect) in [("claude", TranscriptDialect.claude), ("claude-code", .claude), ("codex", .codex), ("grok", .grok), ("grok-build", .grok),
                                ("agy", .antigravity), ("antigravity", .antigravity), ("antigravity-cli", .antigravity), ("pi", .piJournal), ("omp", .piJournal)] {
            #expect(AgentCatalog.profile(forHerdrName: kind).transcript == dialect, "\(kind)")
        }
        for kind in ["opencode", "copilot", "gemini", "future-agent", ""] {
            #expect(AgentCatalog.profile(forHerdrName: kind).transcript == nil, "\(kind)")
        }
        for dialect in TranscriptDialect.all {
            let path = "/home/demo/t.jsonl"
            #expect((dialect.location(kind: "path", value: path, cwd: "/w") != nil) == (dialect.reportedPathLocator != nil), "\(dialect.name)")
            #expect(dialect.location(kind: "id", value: "abc-1", cwd: "/w")?.locator == dialect.locator)
            #expect(dialect.location(kind: "other", value: "x", cwd: "/w") == nil)
        }
    }

    @Test("只有 Claude Code 有 subagent;Claude Code 與 Antigravity 有 session 狀態;slash 選單來源依方言")
    func capabilities() {
        #expect(TranscriptDialect.all.filter(\.supportsSubagents) == [.claude])
        #expect(TranscriptDialect.all.filter(\.readsSessionStatus) == [.claude, .antigravity])
        #expect(TranscriptDialect.claude.slashMenu == .discovered)
        #expect(TranscriptDialect.piJournal.slashMenu == .none)
    }

    @Test("每份方言記錄驗證過(或文件描述)的 Agent 版本")
    func everyDialectRecordsAnAgentVersion() {
        for dialect in TranscriptDialect.all {
            switch dialect.verification {
            case .verified(let version), .unverified(let version): #expect(!version.isEmpty, "\(dialect.name)")
            }
        }
    }
}
