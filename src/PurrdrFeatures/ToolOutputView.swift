import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 被截斷的工具輸出要讀全文時,從對話取得讀取 model(`ConversationView` 注入;沒有注入的畫面沒有「讀取全文」)。
struct ToolOutputContext {
    /// 能不能提供「讀取全文」(沒有副作用,畫面計算中呼叫)。
    var canRead: @MainActor () -> Bool = { false }
    /// 按下「讀取全文」時才取得(建立)讀取 model。
    var model: @MainActor (String) -> ToolOutputModel? = { _ in nil }
}

extension EnvironmentValues {
    @Entry var toolOutputContext = ToolOutputContext()
}

/// 展開的工具輸出下方的「讀取全文」(#901)。按了才開始請求;全文在 sheet 裡分段惰性顯示,
/// 所以列高不隨輸出長度改變(不影響聊天列表的列高估計)。
struct ToolOutputButton: View {
    let source: String
    @Environment(\.toolOutputContext) private var context
    @State private var showing = false
    @State private var opened: ToolOutputModel?

    var body: some View {
        if context.canRead() {
            Button {
                opened = context.model(source)
                showing = opened != nil
            } label: {
                Label("Read Full Output", systemImage: "text.alignleft")
                    .font(.footnote)
            }
            .listAction()
            .accessibilityIdentifier("conversation.toolOutput.readFull")
            .presentedSheet(isPresented: $showing) {
                if let opened { ToolOutputSheet(model: opened) }
            }
        }
    }
}

/// 全文畫面:進度、失敗(原因與重試)、取消(離開畫面停止讀取)、超過上限時的說明。
struct ToolOutputSheet: View {
    let model: ToolOutputModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(model.chunks.enumerated()), id: \.offset) { _, chunk in
                        Text(verbatim: chunk)
                            .font(.purrdr(.identifier))
                            .foregroundStyle(.palette(.inkSecondary))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    status
                        .padding(.top, 12)
                }
                .padding()
            }
            .accessibilityIdentifier("conversation.toolOutput.text")
            .navigationTitle("Full Output")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("conversation.toolOutput.close")
                }
            }
        }
        // 離開畫面或進背景就取消(task 隨 view 結束);回來時從中斷的位置繼續。
        .task(id: TaskKey(attempt: attempt, active: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            await model.load()
        }
    }

    private struct TaskKey: Hashable {
        let attempt: Int
        let active: Bool
    }

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .idle where model.loadedBytes == 0, .loading where model.loadedBytes == 0:
            RowsSkeleton(identifier: "conversation.toolOutput.loading")
        case .idle, .loading:
            // 已經有內容,接著讀後面的。
            VStack(alignment: .leading, spacing: 6) {
                if let progress = model.progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView()
                }
                Text(verbatim: Self.sizeText(loaded: model.loadedBytes, total: model.totalBytes))
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("conversation.toolOutput.loading")
        case .loaded:
            EmptyView()
        case .limited:
            Text("Showing only the first part. The rest is too large to show here.")
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityIdentifier("conversation.toolOutput.limited")
        case .failed(let problem):
            VStack(alignment: .leading, spacing: 8) {
                ErrorLabel(problem.text, area: "ToolOutput", error: problem.descriptor)
                Button("Try Again") { attempt += 1 }
                    .listAction()
                    .accessibilityIdentifier("conversation.toolOutput.retry")
            }
        }
    }

    private static func sizeText(loaded: Int, total: Int) -> String {
        let format = ByteCountFormatter()
        format.countStyle = .file
        guard total > 0 else { return String(localized: "Loading…") }
        return "\(format.string(fromByteCount: Int64(loaded))) / \(format.string(fromByteCount: Int64(total)))"
    }
}
