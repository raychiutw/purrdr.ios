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
    /// 重新連線並重讀各主機。
    var retry: () async -> Void = {}

    /// 選好的主機不能用的原因。
    var selectionReason: NewItemHostReason? {
        list.rows(selected: selection).first { $0.id == selection }?.reason
    }
}

/// 載入中的整張表單(#1749):連主機那一格也是骨架。
struct NewItemSkeletonSection: View {
    var body: some View {
        Section {
            RowsSkeleton(count: 6, identifier: "newItem.loading")
        }
    }
}

/// 讀不到時的原因與重試。
struct NewItemRetrySection<Reason: View>: View {
    @ViewBuilder var reason: Reason
    let retry: () async -> Void

    var body: some View {
        Section {
            reason
            Button("Try Again") { Task { await retry() } }
                .listAction()
                .accessibilityIdentifier("newItem.retry")
        }
    }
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

/// 還沒有表單:讀取中是整頁骨架;都不能選時是主機這一格與重試。
struct NewItemHostsOnlyView: View {
    let title: LocalizedStringKey
    let choice: NewItemHostChoice
    var isLoading = false

    var body: some View {
        Form {
            Group {
                if isLoading {
                    NewItemSkeletonSection()
                } else {
                    NewItemHostSection(choice: choice)
                    NewItemRetrySection(reason: { EmptyView() }, retry: choice.retry)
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
