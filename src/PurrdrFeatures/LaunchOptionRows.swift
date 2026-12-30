import PurrdrAgentFeatures
import PurrdrDesign
import SwiftUI

/// 模型與推理強度兩列(選填):清單與預設都由主機回報,沒得選時整區不出現。
struct LaunchOptionRows: View {
    let choices: LaunchChoices
    @Binding var model: String?
    @Binding var effort: String?
    /// accessibility identifier 前綴(`newChat`、`newItem`)。
    let prefix: String

    var body: some View {
        if choices.showsModelRow {
            Section {
                NavigationLink {
                    LaunchChoicePage(
                        title: "Model", defaultTitle: choices.defaultModelDisplay,
                        choices: choices.modelChoices.map { ($0.value, $0.display, nil) }, selection: $model, identifier: "\(prefix).model")
                } label: {
                    LabeledContent("Model") {
                        Text(verbatim: choices.modelChoices.first { $0.value == model }?.display
                            ?? NewChatView.defaultLabel(choices.defaultModelDisplay))
                    }
                }
                .accessibilityIdentifier("\(prefix).modelRow")
                if choices.showsEffortRow {
                    NavigationLink {
                        LaunchChoicePage(
                            title: "Reasoning Effort", defaultTitle: choices.defaultEffortDisplay,
                            choices: choices.effortChoices.map { ($0.value, $0.display, $0.badge) }, selection: $effort,
                            identifier: "\(prefix).effort")
                    } label: {
                        LabeledContent("Reasoning Effort") {
                            Text(verbatim: choices.effortChoices.first { $0.value == effort }?.display
                                ?? NewChatView.defaultLabel(choices.defaultEffortDisplay))
                        }
                    }
                    .accessibilityIdentifier("\(prefix).effortRow")
                }
            } header: {
                Text("Model and Reasoning Effort")
                    .foregroundStyle(.palette(.inkSecondary))
            } footer: {
                if choices.effortMayBeIgnored, effort != nil {
                    Text("Your host may override the reasoning effort.")
                        .accessibilityIdentifier("\(prefix).effortMayBeIgnored")
                }
            }
        }
    }
}
