import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 共用的安裝步驟(#1581):上面選主機的系統,下面是那個系統的步驟與可拷貝、分享的指令。
/// 新增主機引導、中繼引導與 SSH 代裝失敗的備用都用它。
struct HostInstallStepsView: View {
    @Binding var system: HostOperatingSystem
    let connection: HostConfiguration.ConnectionMethod

    var body: some View {
        VStack(spacing: GuideMetrics.cardSpacing) {
            HostSystemChoice(selection: Binding(get: { system }, set: { if let choice = $0 { system = choice } }))
            InstructionSteps(steps: HostServiceInstallGuide.steps(for: system, connection: connection))
        }
    }
}

/// 主機系統的選擇控制(DESIGN):選項攤開成列尾打勾的勾選列,不用分段控制;大字級也放得下。
struct HostSystemChoice: View {
    @Binding var selection: HostOperatingSystem?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.systems, id: \.rawValue) { choice in
                Button {
                    selection = choice
                } label: {
                    HStack {
                        Text(verbatim: Self.name(of: choice))
                            .foregroundStyle(.palette(.ink))
                        Spacer(minLength: 8)
                        if selection == choice {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(.palette(.ink))
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == choice ? .isSelected : [])
                .accessibilityIdentifier("hostInstall.system.\(choice.rawValue)")
                if choice != Self.systems.last {
                    Divider()
                }
            }
        }
        .guideCard()
    }

    private static let systems: [HostOperatingSystem] = [.macOS, .linux, .windows]

    private static func name(of system: HostOperatingSystem) -> String {
        switch system {
        case .macOS: "macOS"
        case .linux: "Linux"
        case .windows: "Windows"
        }
    }
}

/// 編號的步驟卡片;帶子項目的那一步是預設收合的進階區。
struct InstructionSteps: View {
    let steps: [AddHostGuideInstruction]

    var body: some View {
        VStack(spacing: GuideMetrics.cardSpacing) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, instruction in
                if instruction.details.isEmpty {
                    numberedCard(index: index, instruction: instruction)
                } else {
                    collapsibleCard(instruction)
                }
            }
        }
    }

    private func numberedCard(index: Int, instruction: AddHostGuideInstruction) -> some View {
        NumberedStep(number: index + 1) {
            InstructionView(instruction: instruction)
        }
        .guideCard()
        .accessibilityElement(children: .contain)
    }

    /// 進階區:預設收合,標題可用 VoiceOver 展開。
    private func collapsibleCard(_ instruction: AddHostGuideInstruction) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(instruction.details.enumerated()), id: \.offset) { _, detail in
                    InstructionView(instruction: detail)
                }
            }
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(instruction.detailsTitle ?? instruction.text)
                    .font(.body.weight(.semibold))
                if instruction.detailsTitle != nil {
                    Text(instruction.text)
                        .font(.subheadline)
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
        }
        .guideCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide.advanced")
    }
}
