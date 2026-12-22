import PurrdrCore
import SwiftUI

/// 共用的安裝步驟(#1581):上面選主機的系統,下面是那個系統的步驟與可拷貝、分享的指令。
/// 新增主機引導、中繼引導與 SSH 代裝失敗的備用都用它。
struct HostInstallStepsView: View {
    @Binding var system: HostOperatingSystem
    let connection: HostConfiguration.ConnectionMethod

    var body: some View {
        VStack(spacing: 12) {
            systemChoice
            InstructionSteps(steps: HostServiceInstallGuide.steps(for: system, connection: connection))
        }
    }

    /// 選擇控制(DESIGN):選項攤開成列尾打勾的勾選列,不用分段控制;大字級也放得下。
    private var systemChoice: some View {
        VStack(spacing: 0) {
            ForEach(Self.systems, id: \.rawValue) { choice in
                Button {
                    system = choice
                } label: {
                    HStack {
                        Text(verbatim: Self.name(of: choice))
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 8)
                        if system == choice {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.primary)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(system == choice ? .isSelected : [])
                .accessibilityIdentifier("hostInstall.system.\(choice.rawValue)")
                if choice != Self.systems.last {
                    Divider().padding(.leading, 14)
                }
            }
        }
        .background(AppSurface.card, in: .rect(cornerRadius: 18))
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
    @ScaledMetric(relativeTo: .footnote) private var numberSize = 26.0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 12) {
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
        // 最大幾級字時數字放在文字上面,並排會讓文字只剩很窄的一欄。
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            // 淺色模式的主色很淺,白字對它只有約 2.5:1(#1416),無障礙稽核會擋;
            // 步驟數字承載文字,所以用淡主色底加主要文字色,不用 prominentFill。
            Text(verbatim: "\(index + 1)")
                .font(.footnote.bold())
                .foregroundStyle(.primary)
                .frame(width: numberSize, height: numberSize)
                .background(.softAccentFill(opacity: 0.2), in: .circle)
                .accessibilityHidden(true)
            InstructionView(instruction: instruction)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppSurface.card, in: .rect(cornerRadius: 18))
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
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppSurface.card, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide.advanced")
    }
}
