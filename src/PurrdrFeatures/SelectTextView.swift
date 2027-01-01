#if canImport(UIKit)
import PurrdrAgentFeatures
import SwiftUI
import UIKit

/// 終端機「選取文字」頁(#896):唯讀、等寬、可自由選取與複製的文字。開啟時捲到最底(最新內容)。
struct SelectTextView: View {
    let model: SelectableTextModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("terminal.selectText.done")
                    }
                }
        }
        .task { await model.load() }
    }

    @ViewBuilder
    private var content: some View {
        if let text = model.text {
            SelectableTextBody(text: text)
                .accessibilityIdentifier("terminal.selectText.text")
        } else if let error = model.error {
            ContentUnavailableView {
                ErrorLabel(error.text, area: "TerminalSelectText", error: error.descriptor)
            }
            .emptyStateLabels()
            .scrollableEmptyState()
        } else {
            PageSkeleton(identifier: "terminal.selectText.loading")
        }
    }
}

/// 唯讀可選取的等寬文字(`UITextView`:SwiftUI 的 `Text` 選取不能框選範圍)。
private struct SelectableTextBody: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.adjustsFontForContentSizeCategory = true
        view.font = UIFont.purrdr(.command)
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        // 使用者正在選取時不換掉內容(主機依據晚到)。
        guard view.text != text, view.selectedRange.length == 0 else { return }
        view.text = text
        // 最新的內容在最底:開啟時捲到底。
        let length = (text as NSString).length
        view.scrollRangeToVisible(NSRange(location: max(0, length - 1), length: min(1, length)))
    }
}
#endif
