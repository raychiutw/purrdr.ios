import PurrdrAgentFeatures
import PurrdrDesign
import SwiftUI

extension NewItemComputerReason {
    var text: String {
        switch self {
        case .offline: String(localized: "Offline")
        case .notPaired: String(localized: "Not Paired on This Device")
        case .needsCheck: String(localized: "Check This Host Again")
        case .hostServiceUpdate: String(localized: "Update the Host Service")
        case .toolTooOld(let name): String(localized: "\(name) on that host is too old to start a chat.")
        case .toolNotReady(let name): String(localized: "\(name) isn’t ready on that host yet.")
        case .source(let reason): reason.text
        }
    }
}

/// 表單第一格要畫的內容。
struct NewItemComputerChoice {
    let list: NewItemComputerList
    let selection: HostSelection?
    let select: (HostSelection) -> Void
}

/// 新增表單的第一格:電腦。不能選的照樣列出並寫原因。
struct NewItemComputerSection: View {
    let choice: NewItemComputerChoice
    /// 開始或建立中不能換電腦。
    var isBusy = false

    var body: some View {
        Section {
            ForEach(choice.list.rows(selected: choice.selection)) { computer in
                let isSelected = computer.id == choice.selection
                Button {
                    choice.select(computer.id)
                } label: {
                    HStack {
                        Label {
                            NewChatRowLabel(
                                title: Text(verbatim: computer.host.name),
                                detail: computer.reason.map { .init(text: $0.text, font: .footnote) })
                        } icon: {
                            Image(symbolName: computer.host.icon.symbol ?? "desktopcomputer")
                        }
                        Spacer(minLength: 8)
                        // iconColor:exempt 勾選列尾的選中打勾
                        if isSelected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .listAction()
                .disabled(isBusy || computer.reason != nil)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("newItem.host.\(computer.id.storedValue)")
            }
        } header: {
            Text("Computer").foregroundStyle(.palette(.inkSecondary))
        }
    }
}

/// 還沒有能開表單的電腦(都不能選):只有電腦這一格。
struct NewItemComputersOnlyView: View {
    let title: LocalizedStringKey
    let choice: NewItemComputerChoice

    var body: some View {
        Form {
            Group {
                NewItemComputerSection(choice: choice)
            }
            .listRow()
        }
        .accessibilityIdentifier("newItem.computers")
        .appGroupedList()
        .navigationTitle(title)
        .hidesCollapsedTitle()
    }
}
