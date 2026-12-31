import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// Bot 分頁沒有主機能用 Bot 時提示什麼(#1740)。判斷只看各主機的狀態;工具名稱由主機給。
@Suite("Bot 分頁:沒有主機能用 Bot 時的提示")
struct BotSetupTests {
    static let mini = HostOption(id: .host(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!), name: "Mac mini")
    static let work = HostOption(id: .host(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!), name: "Work PC")

    /// herdr 加上指定狀態的對話來源工具。
    static func ades(_ state: ADEStatus.State) -> HostADEs {
        HostADEs(
            reported: [ADEStatus(id: "herdr", name: "herdr", state: .available, version: "0.9.5"),
                       ADEStatus(id: "orca", name: "Orca", state: state)],
            link: .init())
    }

    static func tool(_ state: ADEStatus.State) -> BotSetupAction { .toolSetup(ades(state).sourceTool!) }

    static let offers = CreationCatalog(sources: [
        CreationSource(id: "orca", name: "Orca", offers: [CreationOffer(kind: .bot)])
    ])
    static let blocked = CreationCatalog(sources: [
        CreationSource(id: "orca", name: "Orca", offers: [CreationOffer(kind: .bot, unavailable: .featureDisabled)])
    ])

    static let usable = NewItemHostFacts(link: .connected, ades: ades(.available), hasSources: true, creation: .loaded(offers))
    static let missing = NewItemHostFacts(link: .connected, ades: ades(.notInstalled), creation: .loaded(CreationCatalog(sources: [])))
    static let unpaired = NewItemHostFacts(link: .connected, ades: ades(.notPaired), creation: .loaded(CreationCatalog(sources: [])))
    static let outdated = NewItemHostFacts(link: .connected, needsHostServiceUpdate: true, ades: ades(.notInstalled))
    static let offline = NewItemHostFacts(link: .offline, hasConnected: false)

    static func one(_ facts: NewItemHostFacts, readOnly: Bool = false) -> [BotSetupHost] {
        [BotSetupHost(host: mini, facts: facts, isReadOnly: readOnly)]
    }

    static func prompt(_ kind: BotSetupPrompt.Kind, _ rows: BotSetupPrompt.Row...) -> BotSetup {
        .prompt(BotSetupPrompt(kind: kind, rows: rows))
    }

    struct Case: CustomTestStringConvertible, Sendable {
        var name: String
        var hosts: [BotSetupHost]
        var expected: BotSetup
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        .init(name: "沒有主機:由原本的「沒有主機」畫面處理", hosts: [], expected: .none),
        .init(name: "能用 Bot:不提示", hosts: one(usable), expected: .none),
        .init(name: "沒裝工具:安裝", hosts: one(missing),
              expected: prompt(.install(name: "Orca"), .init(mini, action: tool(.notInstalled)))),
        .init(name: "裝了沒配對:連接", hosts: one(unpaired),
              expected: prompt(.connect(name: "Orca"), .init(mini, action: tool(.notPaired)))),
        .init(name: "裝了沒啟動:連接", hosts: one(.init(link: .connected, ades: ades(.notRunning))),
              expected: prompt(.connect(name: "Orca"), .init(mini, action: tool(.notRunning)))),
        .init(name: "要重新配對:連接", hosts: one(.init(link: .connected, ades: ades(.reconnectRequired))),
              expected: prompt(.connect(name: "Orca"), .init(mini, action: tool(.reconnectRequired)))),
        .init(name: "要更新主機服務", hosts: one(outdated),
              expected: prompt(.updateHostService, .init(mini, action: .hostService))),
        .init(name: "主機服務沒有新增能力", hosts: one(.init(link: .connected, ades: ades(.available), hasSources: true, creation: .unsupported)),
              expected: prompt(.updateHostService, .init(mini, action: .hostService))),
        .init(name: "離線", hosts: one(offline), expected: prompt(.offline, .init(mini, action: .connection))),
        .init(name: "還沒配對這支裝置", hosts: one(.init(link: .needsPairing, hasConnected: false)),
              expected: prompt(.pair, .init(mini, action: .connection))),
        .init(name: "要重新確認主機", hosts: one(.init(link: .needsReconfirmation, hasConnected: false)),
              expected: prompt(.pair, .init(mini, action: .connection))),
        .init(name: "連線中:骨架", hosts: one(.init(link: .connecting, hasConnected: false)), expected: .reading),
        .init(name: "工具清單還在讀:骨架", hosts: one(.init(link: .connected)), expected: .reading),
        .init(name: "工具可用、能新增什麼還在讀:骨架", hosts: one(.init(link: .connected, ades: ades(.available))), expected: .reading),
        .init(name: "來源回報不能新增 Bot:維持原本的空狀態",
              hosts: one(.init(link: .connected, ades: ades(.available), hasSources: true, creation: .loaded(blocked))),
              expected: .none),
        .init(name: "工具好好的但來源關掉這一項:那一列寫來源給的原因",
              hosts: [BotSetupHost(host: mini, facts: .init(link: .connected, ades: ades(.available), hasSources: true, creation: .loaded(blocked))),
                      BotSetupHost(host: work, facts: missing)],
              expected: prompt(.install(name: "Orca"),
                               .init(mini, reason: .host(.source(.featureDisabled))), .init(work, action: tool(.notInstalled)))),
        .init(name: "一台能用、一台沒裝:不提示",
              hosts: [BotSetupHost(host: mini, facts: missing), BotSetupHost(host: work, facts: usable)], expected: .none),
        .init(name: "一台能用、一台還在讀:不提示",
              hosts: [BotSetupHost(host: mini, facts: .init(link: .connecting, hasConnected: false)), BotSetupHost(host: work, facts: usable)],
              expected: .none),
        .init(name: "一台沒裝、一台還在讀:先不下結論",
              hosts: [BotSetupHost(host: mini, facts: missing), BotSetupHost(host: work, facts: .init(link: .connected))], expected: .reading),
        .init(name: "結果不明的那一份還留著:不提示", hosts: [BotSetupHost(host: mini, facts: offline, keepsDraft: true)], expected: .none),
        .init(name: "連接優先於安裝;另一台寫原因",
              hosts: [BotSetupHost(host: mini, facts: missing), BotSetupHost(host: work, facts: unpaired)],
              expected: prompt(.connect(name: "Orca"),
                               .init(mini, reason: .notInstalled(name: "Orca")), .init(work, action: tool(.notPaired)))),
        .init(name: "安裝優先於更新與離線",
              hosts: [BotSetupHost(host: mini, facts: offline), BotSetupHost(host: work, facts: missing)],
              expected: prompt(.install(name: "Orca"),
                               .init(mini, reason: .host(.offline)), .init(work, action: tool(.notInstalled)))),
        .init(name: "更新優先於離線",
              hosts: [BotSetupHost(host: mini, facts: offline), BotSetupHost(host: work, facts: outdated)],
              expected: prompt(.updateHostService, .init(mini, reason: .host(.offline)), .init(work, action: .hostService))),
        .init(name: "唯讀裝置:只說明,沒有動作", hosts: one(unpaired, readOnly: true),
              expected: prompt(.connect(name: "Orca"), .init(mini, reason: .readOnly))),
        .init(name: "唯讀那台只能看,改提示能做的那台",
              hosts: [BotSetupHost(host: mini, facts: unpaired, isReadOnly: true), BotSetupHost(host: work, facts: missing)],
              expected: prompt(.install(name: "Orca"), .init(mini, reason: .readOnly), .init(work, action: tool(.notInstalled)))),
    ]

    @Test("各種狀態的提示與可選的主機", arguments: cases)
    func setup(_ item: Case) {
        #expect(BotSetup.of(item.hosts) == item.expected)
    }
}
