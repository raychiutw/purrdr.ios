#if canImport(UIKit)
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI
import UIKit

/// `mermaid` 程式碼區塊畫成圖(#771):畫好前與畫不出來時顯示原始碼，失敗另附原因;點圖放大。
/// 列高的變化交給列表的補償(#765),錨點列與上方不動;畫過的結果同步從快取取得，列重用時不跳。
struct MermaidBlockView: View {
    let source: String
    @State private var rendered: RenderedOutcome?
    @State private var snapshot: SnapshotImage?
    @State private var viewer: ImageViewerItem?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private struct RenderedOutcome {
        var source: String
        var outcome: MermaidRenderOutcome
    }

    private struct SnapshotRequest: Equatable {
        var svg: String
        var palette: MermaidPalette
    }

    private struct SnapshotImage {
        var request: SnapshotRequest
        var image: UIImage?
    }

    /// 放大時的點陣邊長上限，避免巨大的圖吃光記憶體。
    private static let maximumZoomPixels = 4096.0

    private var outcome: MermaidRenderOutcome? {
        if let rendered, rendered.source == source { return rendered.outcome }
        return MermaidEngine.shared.cachedOutcome(for: source)
    }

    private var palette: MermaidPalette {
        MermaidPalette.standard(
            appearance: colorScheme == .dark ? .dark : .light, increasedContrast: colorSchemeContrast == .increased)
    }

    var body: some View {
        content
            .task(id: source) {
                let result = await MermaidEngine.shared.render(source)
                rendered = RenderedOutcome(source: source, outcome: result)
            }
            .presentedImageViewer(item: $viewer)
    }

    @ViewBuilder
    private var content: some View {
        switch outcome {
        case nil:
            CodeBlockView(language: "mermaid", code: source)
        case .drawing(let drawing):
            diagram(drawing)
        case .webSnapshot(let svg, let size):
            webSnapshot(svg: svg, size: size)
        case .failed(let failure):
            failureView(failure)
        }
    }

    private func diagram(_ drawing: MermaidDrawing) -> some View {
        let currentPalette = palette
        return framed(size: drawing.size) {
            Canvas { context, canvasSize in
                context.withCGContext { cgContext in
                    MermaidRenderer.draw(drawing, palette: currentPalette, in: cgContext, size: canvasSize)
                }
            }
        } onZoom: {
            let scale = min(4, Self.maximumZoomPixels / max(drawing.size.width, drawing.size.height, 1))
            guard let data = MermaidRenderer.image(drawing, palette: currentPalette, scale: scale).pngData() else { return }
            viewer = ImageViewerItem(data: data, name: "Mermaid")
        }
    }

    @ViewBuilder
    private func webSnapshot(svg: String, size: MermaidSize) -> some View {
        let request = SnapshotRequest(svg: svg, palette: palette)
        let current = snapshot?.request == request ? snapshot : nil
        if let current, current.image == nil {
            failureView(.engineUnavailable)
        } else {
            framed(size: size) {
                // 快照還沒好時先占同樣大小，換上時高度不變。
                if let image = current?.image {
                    Image(uiImage: image).resizable()
                } else {
                    Color.clear
                }
            } onZoom: {
                guard let data = current?.image?.pngData() else { return }
                viewer = ImageViewerItem(data: data, name: "Mermaid")
            }
            .task(id: request) {
                let image = await MermaidWebSnapshot.image(svg: svg, size: size, palette: request.palette)
                snapshot = SnapshotImage(request: request, image: image)
            }
        }
    }

    private func framed<Content: View>(
        size: MermaidSize, @ViewBuilder content: () -> Content, onZoom: @escaping () -> Void
    ) -> some View {
        let aspectRatio = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        // 不加底色：圖裡遮線用的標籤底是頁面底色。
        return Button(action: onZoom) {
            content()
                .aspectRatio(aspectRatio, contentMode: .fit)
                .frame(maxWidth: size.width)
                .frame(maxWidth: .infinity)
                .padding(12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(ContentFrame.shape.strokeBorder(.palette(.separator)))
        .accessibilityLabel(Text("Diagram"))
        .accessibilityHint(Text("Opens the diagram larger."))
        .accessibilityIdentifier("conversation.mermaid")
    }

    /// 只記失敗的種類碼,不帶 pele 的說明原文。
    private static func descriptor(_ failure: MermaidFailure) -> ErrorDescriptor {
        let code = switch failure {
        case .empty: "empty"
        case .tooLarge: "tooLarge"
        case .timedOut: "timedOut"
        case .syntax: "syntax"
        case .unsupportedDiagram: "unsupportedDiagram"
        case .limitExceeded: "limitExceeded"
        case .engineError: "engineError"
        case .engineUnavailable: "engineUnavailable"
        case .undrawable: "undrawable"
        }
        return ErrorDescriptor(category: "MermaidFailure", code: code)
    }

    private func failureView(_ failure: MermaidFailure) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ErrorLabel(Self.reason(failure), area: "MermaidBlockView", error: Self.descriptor(failure))
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityIdentifier("conversation.mermaid.failure")
            if case .syntax(let detail) = failure {
                Text(verbatim: detail)
                    .font(.purrdr(.identifier))
                    .foregroundStyle(.palette(.inkSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            CodeBlockView(language: "mermaid", code: source)
        }
    }

    static func reason(_ failure: MermaidFailure) -> String {
        switch failure {
        case .empty:
            String(localized: "The diagram is empty.")
        case .tooLarge, .limitExceeded:
            String(localized: "The diagram is too large to draw.")
        case .timedOut:
            String(localized: "Drawing the diagram took too long.")
        case .syntax:
            String(localized: "The diagram has a mistake:")
        case .unsupportedDiagram:
            String(localized: "This kind of diagram isn’t supported.")
        case .engineError, .engineUnavailable, .undrawable:
            String(localized: "Couldn’t draw this diagram.")
        }
    }
}
#endif
