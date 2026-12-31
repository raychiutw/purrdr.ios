import PurrdrAgentFeatures
import PurrdrDesign
import SwiftUI

extension NewItemHostReason {
    var text: String {
        switch self {
        case .offline: String(localized: "Offline")
        case .notPaired: String(localized: "Not Paired on This Device")
        case .needsCheck: String(localized: "Check This Host Again")
        case .hostServiceUpdate: String(localized: "Update the Host Service")
        case .toolTooOld(let name): String(localized: "\(name) on that host is too old to start a chat.")
        case .toolNotReady(let name): String(localized: "\(name) isn’t ready on that host yet.")
        case .source(let reason): reason.text
        case .toolMissing: String(localized: "This host can’t create this right now.")
        case .connecting: String(localized: "Connecting…")
        }
    }
}

/// 表單第一格要畫的內容。
struct NewItemHostChoice {
    let list: NewItemHostList
    let selection: HostSelection?
    /// 預設要選的那一台;還在讀時先列出來。
    let preferred: HostSelection
    let select: (HostSelection) -> Void
}

/// 新增表單的第一格:主機。不能選的照樣列出並寫原因。
struct NewItemHostSection: View {
    let choice: NewItemHostChoice
    /// 開始或建立中不能換主機。
    var isBusy = false

    var body: some View {
        Section {
            ForEach(choice.list.rows(selected: choice.selection, waitingFor: choice.preferred)) { row in
                let isSelected = row.id == choice.selection
                Button {
                    choice.select(row.id)
                } label: {
                    HStack {
                        Label {
                            NewChatRowLabel(
                                title: Text(verbatim: row.host.name),
                                detail: row.reason.map { .init(text: $0.text, font: .footnote) })
                        } icon: {
                            HostIconBadge(row.host.icon, diameter: 28)
                        }
                        Spacer(minLength: 8)
                        // iconColor:exempt 勾選列尾的選中打勾
                        if isSelected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .listAction()
                .disabled(isBusy || row.reason != nil)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("newItem.host.\(row.id.storedValue)")
            }
        } header: {
            Text("Host").foregroundStyle(.palette(.inkSecondary))
        }
    }
}

/// 還沒有能開表單的主機(都不能選):只有主機這一格。
struct NewItemHostsOnlyView: View {
    let title: LocalizedStringKey
    let choice: NewItemHostChoice
    /// 主機欄位以外的還沒讀到。
    var isLoading = false

    var body: some View {
        Form {
            Group {
                NewItemHostSection(choice: choice)
                if isLoading {
                    Section { RowsSkeleton(identifier: "newItem.loading") }
                }
            }
            .listRow()
        }
        .accessibilityIdentifier("newItem.hosts")
        .appGroupedList()
        .navigationTitle(title)
        .hidesCollapsedTitle()
    }
}
