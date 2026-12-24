import PurrdrAgentFeatures
import PurrdrDesign
import SwiftUI

/// 連線失敗的畫面(#898):有分段診斷時顯示 headline、每一段的狀態與一步一句的下一步;
/// 沒有診斷(儲存失敗等)時只顯示說明。原始內容收進預設收合的「Details」。
/// 新增主機引導與主機編輯頁共用,兩處說法一致。
struct ConnectionFailureView: View {
    let message: DisplayedError
    let diagnosis: ConnectionDiagnosis?
    /// 進階資訊(原始錯誤內容;沒有時 `nil`)。
    let details: String?
    /// 顯示錯誤的畫面識別(操作記錄用)。
    let area: String
    /// 區分兩個畫面的識別碼前綴(`guide`、`hostEditor`)。
    let idPrefix: String

    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ErrorLabel(diagnosis?.headline ?? message.text, area: area, error: message.descriptor)
                .accessibilityIdentifier("\(idPrefix).result")
            if let diagnosis {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(diagnosis.segments.enumerated()), id: \.offset) { _, segment in
                        segmentRow(segment)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("\(idPrefix).diagnosis.segments")
                ForEach(Array(diagnosis.steps.enumerated()), id: \.offset) { _, step in
                    InstructionView(instruction: AddHostGuideInstruction(text: step.text, command: step.command))
                }
            }
            if let details {
                // 不用 DisclosureGroup:這個畫面常被放進外層的 DisclosureGroup(主機狀態卡的「查看原因」),
                // 巢狀時內層點不開(實機與 UI 測試都重現),所以用明確的狀態與按鈕。
                Button {
                    withAnimation { showsDetails.toggle() }
                } label: {
                    HStack {
                        Text("Details")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(showsDetails ? 90 : 0))
                            .foregroundStyle(.palette(.inkSecondary))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)  // listAction:exempt 展開列,沿用內文色
                .accessibilityIdentifier("\(idPrefix).detailsToggle")
                .accessibilityAddTraits(.isButton)
                .accessibilityValue(showsDetails ? Text("Expanded") : Text("Collapsed"))
                .font(.footnote)
                if showsDetails {
                    Text(verbatim: details)
                        .font(.purrdr(.command))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("\(idPrefix).details")
                }
            }
        }
    }

    private func segmentRow(_ segment: ConnectionDiagnosis.Segment) -> some View {
        Label {
            Text(segment.title)
        } icon: {
            switch segment.status {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.palette(.accentText)) // iconColor:exempt 成功打勾
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.palette(.destructive))
            case .unknown: Image(systemName: "questionmark.circle").foregroundStyle(.palette(.inkSecondary))
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(segment.title), \(statusText(segment.status))"))
    }

    private func statusText(_ status: ConnectionDiagnosis.Segment.Status) -> String {
        switch status {
        case .ok: String(localized: "OK")
        case .failed: String(localized: "Problem")
        case .unknown: String(localized: "Not checked")
        }
    }
}
