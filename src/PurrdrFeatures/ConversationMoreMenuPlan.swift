import Foundation
import PurrdrAgentFeatures
import PurrdrCore

/// 聊天「⋯」選單的項目清單(#515):哪些項目出現、副標寫什麼、停用與原因,畫面只負責畫。
struct ConversationMoreMenuPlan: Equatable {
    enum Item: Hashable {
        case usage, permissionMode, model
        case todos, backgroundAgents
        case gitChanges
    }

    struct Entry: Equatable, Identifiable {
        var item: Item
        var id: Item { item }
        var subtitle: String?
        /// 停用時的原因(同時是副標);可用時是 `nil`。
        var disabledReason: String?
        var isEnabled: Bool { disabledReason == nil }
    }

    struct Input: Equatable {
        var usageSummary: UsageSummary?
        var hasUsage = true
        var hasGitChanges = true
        var hasPermissionMode = false
        var permissionModeSubtitle: String?
        var hasModel = false
        var modelSubtitle: String?
        var todoDone = 0
        var todoTotal = 0
        var hasBackgroundAgents = false
        /// `nil`:還沒問過主機,不知道幾個。
        var runningBackgroundAgents: Int? = 0
        var isReadOnlyDevice = false
        var gitSubtitle: String?
        var gitIsEnabled = true
    }

    var groups: [[Entry]]

    init(_ input: Input) {
        let readOnly = input.isReadOnlyDevice ? String(localized: "Read-only device") : nil
        func entry(_ item: Item, _ subtitle: String?, disabledReason: String? = nil) -> Entry {
            Entry(item: item, subtitle: disabledReason ?? subtitle, disabledReason: disabledReason)
        }

        var first: [Entry] = input.hasUsage ? [entry(.usage, input.usageSummary.map { $0.menuSubtitle })] : []
        if input.hasPermissionMode {
            first.append(entry(.permissionMode, input.permissionModeSubtitle, disabledReason: readOnly))
        }
        if input.hasModel {
            first.append(entry(.model, input.modelSubtitle, disabledReason: readOnly))
        }

        var second: [Entry] = []
        if input.todoTotal > 0 {
            second.append(entry(.todos, String(localized: "\(input.todoDone) of \(input.todoTotal) done")))
        }
        if input.hasBackgroundAgents {
            second.append(entry(.backgroundAgents, input.runningBackgroundAgents.map { String(localized: "\($0) running") }))
        }

        var third: [Entry] = []
        if input.hasGitChanges {
            third.append(
                entry(.gitChanges, input.gitSubtitle, disabledReason: input.gitIsEnabled ? nil : input.gitSubtitle))
        }

        groups = [first, second, third].filter { !$0.isEmpty }
    }
}
