import PurrdrCore
import QuickLook
import SwiftUI

/// 對話列表的列嵌在 `UIHostingConfiguration` 裡，列內的 sheet、全螢幕與導覽沒有可靠的呈現者(#487):
/// `ConversationView` 注入這組能力，列改由對話畫面本身呈現。沒有注入時(其他畫面裡的同一批卡片)維持原本的修飾詞。
struct ConversationPresenter {
    var previewFile: @MainActor (URL) -> Void
    var viewImage: @MainActor (ImageViewerItem) -> Void
    var showSheet: @MainActor (AnyView) -> Void
    var open: @MainActor (DelegationRoute) -> Void
}

/// 非同步載入完成後把預覽檔案交出去的唯一規則:有對話呈現者就直接交給它,沒有(其他畫面)才寫進本地狀態。
/// 列在 UICollectionView 的 cell 裡,載入期間 cell 可能被重用或重建,寫進已失效的 `@State` 不會觸發呈現;
/// 所以所有「載入完才開預覽」的呼叫點(Agent 訊息、檔案卡片、使用者檔案卡片)都經這裡。
enum PreviewDelivery {
    @MainActor
    static func deliver(_ file: URL, via presenter: ConversationPresenter?, fallback: (URL) -> Void) {
        if let presenter { presenter.previewFile(file) } else { fallback(file) }
    }
}

/// 列的展開狀態(工具串、思考、呼叫結果、折疊區塊):存在對話時間軸，列被重用或捲出畫面再回來也維持。
/// 參數是列 id 與列內子項 id(整列為 `nil`)。
struct RowExpansion {
    var isExpanded: @MainActor (String, String?) -> Bool
    var setExpanded: @MainActor (Bool, String, String?) -> Void
}

/// Agent 文字的 Markdown 解析結果來源(時間軸快取)。
struct MarkdownBlockSource {
    var blocks: @MainActor (AgentText) -> [MarkdownBlock]
}

/// 引用 Agent 一段話的動作(#894):把內容放進輸入列。
struct QuoteReplySource {
    var quote: @MainActor (String) -> Void
}

/// 列內某個可展開區塊的狀態來源:有注入列展開狀態與列 id 時存時間軸，否則(其他畫面)用本地 `@State`。
struct ExpansionState: DynamicProperty {
    let partID: String?
    var rowIDOverride: String?
    @State private var localExpanded = false
    @Environment(\.rowExpansion) private var expansion
    @Environment(\.expansionRowID) private var environmentRowID

    init(partID: String?, rowID: String? = nil) {
        self.partID = partID
        self.rowIDOverride = rowID
    }

    var binding: Binding<Bool> {
        guard let expansion, let rowID = rowIDOverride ?? environmentRowID else { return $localExpanded }
        let partID = partID
        // SwiftUI 只在主執行緒讀寫 Binding。
        return Binding(
            get: { MainActor.assumeIsolated { expansion.isExpanded(rowID, partID) } },
            set: { newValue in MainActor.assumeIsolated { expansion.setExpanded(newValue, rowID, partID) } })
    }

}

extension EnvironmentValues {
    @Entry var conversationPresenter: ConversationPresenter?
    @Entry var rowExpansion: RowExpansion?
    /// 目前這一列的時間軸列 id(列內的可展開區塊以它加子項 id 找狀態)。
    @Entry var expansionRowID: String?
    /// Agent 文字的 Markdown 解析結果(時間軸快取);沒有注入時(其他畫面)才自己解析。
    @Entry var markdownBlocks: MarkdownBlockSource?
    /// 引用 Agent 的一段話(#894):把內容放進輸入列;沒有注入時(其他畫面)長按選單不顯示「引用」。
    @Entry var quoteReply: QuoteReplySource?
    /// 這則 Agent 訊息的 Markdown 原文(#894):給「引用整則」用;其他畫面的 Markdown 沒有。
    @Entry var agentMessageMarkdown: String?
    /// 訊息選單由對話列表(UIKit)呈現(#1523);其他畫面(Subagent 等)由訊息自己掛 contextMenu。
    @Entry var messageMenuInList = false
}

/// 對話畫面用的 sheet 內容(`sheet(item:)` 需要 Identifiable)。
struct ConversationSheetContent: Identifiable {
    let id = UUID()
    let content: AnyView
}

private struct PresentedQuickLook: ViewModifier {
    @Binding var file: URL?
    @Environment(\.conversationPresenter) private var presenter

    func body(content: Content) -> some View {
        if let presenter {
            content.onChange(of: file) { _, newFile in
                guard let newFile else { return }
                presenter.previewFile(newFile)
                file = nil
            }
        } else {
            content.quickLookPreview($file)
        }
    }
}

private struct PresentedImageViewer: ViewModifier {
    @Binding var item: ImageViewerItem?
    @Environment(\.conversationPresenter) private var presenter

    func body(content: Content) -> some View {
        if let presenter {
            content.onChange(of: item?.id) {
                guard let shown = item else { return }
                presenter.viewImage(shown)
                item = nil
            }
        } else {
            content.imageViewer(item: $item)
        }
    }
}

private struct PresentedSheet<Sheet: View>: ViewModifier {
    @Binding var isPresented: Bool
    let sheet: () -> Sheet
    @Environment(\.conversationPresenter) private var presenter

    func body(content: Content) -> some View {
        if let presenter {
            content.onChange(of: isPresented) { _, shows in
                guard shows else { return }
                presenter.showSheet(AnyView(sheet()))
                isPresented = false
            }
        } else {
            content.sheet(isPresented: $isPresented) { sheet().interruptionTask() }
        }
    }
}

private struct ListContextMenu<MenuItems: View>: ViewModifier {
    @ViewBuilder let items: () -> MenuItems
    @Environment(\.conversationPresenter) private var presenter

    func body(content: Content) -> some View {
        if presenter != nil {
            content
        } else {
            content.contextMenu(menuItems: items)
        }
    }
}

extension View {
    /// 長按選單:在對話列表裡由列表(UIKit)提供,才能知道選單何時開著(#488);其他畫面(同一批卡片也出現在 Subagent 等畫面)維持 SwiftUI `contextMenu`。
    /// 因此有兩份選單定義:UIKit 側的項目規則集中在 `ChatListMenuPlan`(核心、可測),SwiftUI 側的按鈕由卡片自己畫;兩邊的項目要一起改。
    func listContextMenu<MenuItems: View>(@ViewBuilder items: @escaping () -> MenuItems) -> some View {
        modifier(ListContextMenu(items: items))
    }

    /// 預覽檔案:有對話呈現者時交給它，否則自己呈現。
    func presentedQuickLook(_ file: Binding<URL?>) -> some View {
        modifier(PresentedQuickLook(file: file))
    }

    /// 全螢幕圖片檢視:有對話呈現者時交給它，否則自己呈現。
    func presentedImageViewer(item: Binding<ImageViewerItem?>) -> some View {
        modifier(PresentedImageViewer(item: item))
    }

    /// sheet:有對話呈現者時交給它，否則自己呈現。
    func presentedSheet<Sheet: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Sheet) -> some View {
        modifier(PresentedSheet(isPresented: isPresented, sheet: content))
    }
}

/// 開啟 subagent 畫面:有對話呈現者時由它推入，否則用 `NavigationLink`。
struct DelegationRouteLink<Label: View>: View {
    let route: DelegationRoute
    @ViewBuilder let label: () -> Label
    @Environment(\.conversationPresenter) private var presenter

    var body: some View {
        if let presenter {
            Button { presenter.open(route) } label: { label() }
        } else {
            NavigationLink(value: route) { label() }
        }
    }
}
