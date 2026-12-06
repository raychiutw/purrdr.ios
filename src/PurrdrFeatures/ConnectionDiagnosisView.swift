import PurrdrAgentFeatures
import SwiftUI

/// 分段連線診斷(#898):每一段的狀態、一句 headline、附可拷貝指令的步驟,原始原因收在預設收合的進階資訊。
/// 新增主機引導與主機編輯頁共用同一個畫面。
struct ConnectionDiagnosisView: View {
    let diagnosis: ConnectionDiagnosis
    /// 區分兩個畫面的識別碼前綴(`guide`、`hostEditor`)。
    let idPrefix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(diagnosis.headline)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(idPrefix).diagnosis.headline")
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
            if let reason = diagnosis.rawReason {
                DisclosureGroup("Details") {
                    Text(verbatim: reason)
                        .font(.purrdr(.command))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("\(idPrefix).details")
                }
                .font(.footnote)
            }
        }
    }

    private func segmentRow(_ segment: ConnectionDiagnosis.Segment) -> some View {
        Label {
            Text(segment.title)
        } icon: {
            switch segment.status {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .unknown: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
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
