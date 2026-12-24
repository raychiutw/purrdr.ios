import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 終端機底部的 Claude Code 狀態列(#931):預設收起成一行摘要,點了展開成卡片原樣逐行顯示(等寬字型,不重排),
/// 卡片上方有「收起」。放在按鍵列上方、與按鍵列同一個蓋在終端機底部的容器,展開時終端機內容被往上推(不改格數)。
struct TerminalStatusBarView: View {
    let bar: ReportedStatusBar
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if isExpanded {
                expanded
            } else {
                collapsed
            }
        }
        .background(.surfaceMark(.bar))
    }

    private var collapsed: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                if bar.hasWarning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.palette(.statusNeedsYou))
                        .accessibilityHidden(true)
                }
                // 一行摘要:XXXL 字級也只截斷、不換行撐高。
                Text(verbatim: bar.summary)
                    .font(.purrdr(.command))
                    .foregroundStyle(.palette(.ink))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("terminal.statusBar.summary")
        .accessibilityLabel("Status Bar")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Shows the full status bar")
    }

    private var expanded: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack {
                    Label("Collapse", systemImage: "chevron.down")
                        .font(.footnote)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("terminal.statusBar.collapse")
            .accessibilityValue(accessibilityValue)
            // 原樣逐行:不換行、不重新排版,太寬時橫向捲動。
            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: bar.lines.joined(separator: "\n"))
                    .font(.purrdr(.command))
                    .foregroundStyle(.palette(.ink))
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
            .accessibilityIdentifier("terminal.statusBar.card")
        }
    }

    /// VoiceOver:已收起／已展開,以及有沒有警告。
    private var accessibilityValue: String {
        let state = isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed")
        let warning = bar.hasWarning ? String(localized: "Warning") : String(localized: "No warnings")
        return state + ", " + warning
    }
}
