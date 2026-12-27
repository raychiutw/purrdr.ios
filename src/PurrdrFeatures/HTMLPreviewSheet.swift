import PurrdrCore
import PurrdrDesign
import SwiftUI

#if canImport(UIKit)
import UIKit

/// 把 `HTMLPreviewWebView` 的 WKWebView 放進 SwiftUI;釋放由 sheet 的 `onDisappear` 呼叫 `tearDown()`。
private struct HTMLPreviewWebViewRepresentable: UIViewRepresentable {
    let preview: HTMLPreviewWebView

    func makeUIView(context: Context) -> UIView {
        preview.webView
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// 全螢幕的 HTML 預覽(#772、ADR-0021):頂列關閉、說明一行、其餘是頁面。
struct HTMLPreviewSheet: View {
    let html: String
    @Environment(\.dismiss) private var dismiss
    @State private var preview = HTMLPreviewWebView()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Only jsDelivr, cdnjs, unpkg and Google Fonts can be reached. They can still see your IP address and the paths requested.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("conversation.htmlPreview.privacy")
                Divider()
                HTMLPreviewWebViewRepresentable(preview: preview)
                    .accessibilityIdentifier("conversation.htmlPreview.page")
            }
            .navigationTitle("HTML Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("conversation.htmlPreview.close")
                }
            }
        }
        .task { await preview.load(html: html) }
        .onDisappear { preview.tearDown() }
    }
}
#endif
