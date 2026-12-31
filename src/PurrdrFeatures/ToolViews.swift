import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 這台主機不能新增聊天的原因與下一步(#1716)。
struct NewChatBlocker: Equatable {
    var title: String
    var message: String
    /// 下一步可以設定的工具,每個一顆按鈕。
    var actions: [HostADEs.Tool]

    /// 能新增就是 `nil`。
    /// 手上的不是現在的狀態(離線、重讀失敗、還沒讀到)時不擋。
    init?(_ overview: HostOverview) {
        guard overview.adesAreCurrent else { return nil }
        self.init(overview.ades)
    }

    init?(_ ades: HostADEs) {
        switch ades.newChat {
        case .available, .setUp(.none):
            return nil
        case .onHost(let usable):
            let names = usable.map(\.name).formatted(.list(type: .or))
            title = String(localized: "Start Chats on Your Host")
            message = String(localized: "Open \(names) on that host and start an agent there. It then shows up in Chats.")
            actions = ades.purrdrManaged.map { [$0] } ?? []
        case .setUp(.choose(let tools)):
            title = String(localized: "Pick a Tool First")
            message = String(localized: "Pick the tool you want to use on this host. You can add the other one later.")
            actions = tools
        case .setUp(.setUp(let tool)):
            if tool.needsUpdate {
                title = String(localized: "Update \(tool.name) First")
                message = String(localized: "\(tool.name) on that host is too old to start a chat.")
            } else {
                title = String(localized: "Finish Setting Up \(tool.name)")
                message = String(localized: "\(tool.name) isn’t ready on that host yet.")
            }
            actions = [tool]
        }
    }
}

/// 新增聊天頁在沒有電腦能新增時的內容:原因、下一步(#1716)。
struct NewChatBlockedView: View {
    let blocker: NewChatBlocker
    /// 第一格仍是電腦,換一台就能新增(#1741)。
    let computers: NewItemComputerChoice
    /// 只有已存主機能去設定。
    let setUp: ((HostADEs.Tool) -> Void)?

    var body: some View {
        Form {
            Group {
                NewItemComputerSection(choice: computers)
                Section {
                    ContentUnavailableView {
                        Label(blocker.title, systemImage: "wrench.and.screwdriver")
                    } description: {
                        Text(verbatim: blocker.message)
                    } actions: {
                        if let setUp {
                            ForEach(blocker.actions) { tool in
                                Button("Set Up \(tool.name)") { setUp(tool) } // listAction:exempt 說明列裡的主要按鈕,樣式由 inlineButton 給
                                    .inlineButton(blocker.actions.count == 1 ? InlineButtonKind.primary : InlineButtonKind.secondary)
                                    .accessibilityIdentifier("newChat.setUp.\(tool.id)")
                            }
                        }
                    }
                    .emptyStateLabels()
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("newChat.blocked")
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("New Chat")
        .hidesCollapsedTitle()
    }
}

/// 聊天列表要看的:各主機的工具清單,以及在畫面上時持續讀取。
/// 只帶 model 參照:放進環境值時每次重算都相等,不會讓讀它的畫面跟著重畫。
struct HostToolsAccess {
    let hosts: HostsModel

    /// 清單還沒讀到是 `nil`。
    @MainActor func ades(_ host: HostSelection) -> HostADEs? {
        hosts.overview(for: host).flatMap { $0.adesAreKnown ? $0.ades : nil }
    }

    @MainActor func watch(_ host: HostSelection) async { await hosts.member(for: host).adeStatusModel()?.run() }
}

extension EnvironmentValues {
    @Entry var hostTools: HostToolsAccess?
}
