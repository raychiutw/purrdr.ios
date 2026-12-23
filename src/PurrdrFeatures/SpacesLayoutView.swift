import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// Spaces 版面圖的下一頁(行為規格 F4;#619 起列尾 > 與「顯示版面」都是 push,不再是 sheet):每個 tab 一張分頁圖，點 pane 方塊開聊天或終端機。
///
/// 點方塊只記下目標並返回上一頁;由呼叫端在這一頁離開之後才開(不能在返回的同一刻 push)。
/// 版面圖入口:Spaces 的 Tab 列(多 Pane 的 Tab 點列、長按「Show Layout」)與對話「⋯」的「Show Layout」(iPhone、iPad 一樣,#518)。
struct SpacesLayoutPage: View {
    let workspaceLabel: String
    let layout: SpacesLayout?
    let onChoose: (PaneOpenTarget) -> Void
    /// 推入的頁選了方塊後返回上一頁;寬視窗顯示在對話欄根(列表欄的選取)時沒有上一頁,`dismiss()` 會把選取清掉,所以不返回。
    var popsOnChoose = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SpacesLayoutContent(layout: layout) { target in
            onChoose(target)
            if popsOnChoose { dismiss() }
        }
        .navigationTitle(workspaceLabel)
        .hidesCollapsedTitle()
        .accessibilityIdentifier("layout.page")
    }
}

/// 列表上「顯示版面」的目的地:只帶識別,版面在推入時才從當下的 snapshot 取(不即時更新,行為規格 F4)。
package struct SpacesLayoutRoute: Hashable {
    var host: HostSelection
    var workspaceID: String
    /// 只畫這個 Tab(Tab 列);`nil` 是整個 Workspace。
    var tabID: String?
    var title: String
}

/// 持有版面的容器:navigationDestination 的內容可能被重建,版面只在第一次取。
struct SpacesLayoutDestination: View {
    let route: SpacesLayoutRoute
    let onChoose: (HostSelection, PaneOpenTarget) -> Void
    let popsOnChoose: Bool
    @State private var layout: SpacesLayout?

    init(
        route: SpacesLayoutRoute, snapshot: HostSnapshot?, popsOnChoose: Bool = true,
        onChoose: @escaping (HostSelection, PaneOpenTarget) -> Void
    ) {
        self.route = route
        self.popsOnChoose = popsOnChoose
        self.onChoose = onChoose
        let full = snapshot.flatMap { SpacesLayout(snapshot: $0, workspaceID: route.workspaceID) }
        _layout = State(initialValue: route.tabID.map { tabID in full?.onlyTab(tabID) } ?? full)
    }

    var body: some View {
        SpacesLayoutPage(workspaceLabel: route.title, layout: layout, onChoose: { onChoose(route.host, $0) }, popsOnChoose: popsOnChoose)
    }
}

/// 版面圖的內容(sheet 與 iPad 浮動卡片共用):每個 tab 一張圖;沒有版面時說明。
struct SpacesLayoutContent: View {
    let layout: SpacesLayout?
    /// 最多幾欄(浮動卡片只有 340pt 寬，一欄)。
    var maxColumns = 2
    let onChoose: (PaneOpenTarget) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if let layout, !layout.tabs.isEmpty {
            ScrollView {
                LazyVGrid(columns: columns(for: layout), alignment: .leading, spacing: 20) {
                    ForEach(layout.tabs) { tab in
                        LayoutTabView(tab: tab, onChoose: onChoose)
                    }
                }
                .padding()
            }
        } else {
            ContentUnavailableView(
                "No Layout",
                systemImage: "rectangle.split.3x1",
                description: Text("Couldn’t read this host’s layout.")
            )
            .emptyStateLabels()
            .scrollableEmptyState()
        }
    }

    /// 2 個以上的 tab 排兩欄;AX 字級改一欄，文字才放得下。
    private func columns(for layout: SpacesLayout) -> [GridItem] {
        let count = layout.tabs.count > 1 && !dynamicTypeSize.isAccessibilitySize ? maxColumns : 1
        return Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: count)
    }
}

/// 一個 tab:標題(作用中的強調)+ 依 herdr 版面排好的 pane 方塊。
private struct LayoutTabView: View {
    let tab: SpacesLayout.Tab
    let onChoose: (PaneOpenTarget) -> Void

    private var title: String {
        tab.label ?? String(localized: "Tab \(tab.number)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(tab.isActive ? .semibold : .regular))
                    .foregroundStyle(tab.isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.palette(.inkSecondary)))
                if tab.isActive {
                    Text("Active")
                        .font(.caption)
                        .foregroundStyle(.palette(.inkSecondary))
                }
                if tab.isZoomed {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.palette(.inkSecondary))
                        .accessibilityLabel("Zoomed")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityAddTraits(.isHeader)

            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    ForEach(tab.blocks) { block in
                        LayoutBlockView(block: block, onChoose: onChoose)
                            .frame(width: proxy.size.width * block.frame.width, height: proxy.size.height * block.frame.height)
                            .offset(x: proxy.size.width * block.frame.x, y: proxy.size.height * block.frame.y)
                    }
                }
            }
            .aspectRatio(tab.aspectRatio, contentMode: .fit)
            .padding(3)
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(tab.isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.palette(.separator)), lineWidth: tab.isActive ? 2 : 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("layout.tab.\(tab.id)")
    }

    /// 「名稱、作用中、N 個 pane」。
    private var accessibilityTitle: String {
        var parts = [title]
        if tab.isActive { parts.append(String(localized: "Active")) }
        if tab.isZoomed { parts.append(String(localized: "Zoomed")) }
        parts.append(String(localized: "\(tab.paneCount) panes"))
        return parts.joined(separator: ", ")
    }
}

/// 版面圖 pane 方塊的底與框(#1558):框讓方塊在頁面與 sheet(系統提亮的底)上都看得到邊界。
enum LayoutBlockSurface {
    static let agent = SurfaceMark.layoutAgent
    static let terminal = SurfaceMark.layoutShell
    static let border = PaletteToken.separator
}

/// 一個 pane 方塊。Agent 用填色、shell 用中性色;「需要你」用橙色 `!` 符號加中性底(不只靠顏色);聚焦的 pane 有 2pt tint 外環。
private struct LayoutBlockView: View {
    let block: SpacesLayout.Block
    let onChoose: (PaneOpenTarget) -> Void

    var body: some View {
        Button {
            if let target = block.target { onChoose(target) }
        } label: {
            label
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(6)
                .background(fill, in: .rect(cornerRadius: 6))
                .overlay {
                    if block.isFocused {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 2)
                    } else {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(.palette(LayoutBlockSurface.border), lineWidth: 1)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(block.target == nil)
        .padding(2)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
        .accessibilityIdentifier("layout.block.\(block.id)")
    }

    @ViewBuilder
    private var label: some View {
        switch block.content {
        case .agent(let name, let detail, let status):
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: status.symbol)
                        .foregroundStyle(status.tone.style)
                    Text(name).font(.caption.weight(.semibold))
                }
                if let detail {
                    // Agent 方塊底是 `bubble-agent`,次要文字色在深色不到 4.5:1,用主要色(大小已有層次)。
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.palette(.ink))
                }
            }
            .lineLimit(2)
        case .terminal(let program):
            Label {
                Text(program.isEmpty ? String(localized: "Terminal") : program)
                    .font(.purrdr(.identifier))
            } icon: {
                Image(symbolName: TerminalSymbol.name)
            }
            .foregroundStyle(.palette(.inkSecondary))
            .lineLimit(2)
        case .unavailable:
            Image(systemName: "questionmark")
                .foregroundStyle(.palette(.inkSecondary))
        }
    }

    private var fill: AnyShapeStyle {
        switch block.content {
        case .agent: AnyShapeStyle(Color.surfaceMark(LayoutBlockSurface.agent))
        case .terminal, .unavailable: AnyShapeStyle(Color.surfaceMark(LayoutBlockSurface.terminal))
        }
    }

    /// 「Claude Code、標題、狀態、已聚焦」。
    private var accessibilityLabel: String {
        var parts: [String] = []
        switch block.content {
        case .agent(let name, let detail, let status):
            parts.append(name)
            if let detail { parts.append(detail) }
            parts.append(String(localized: status.title))
        case .terminal(let program):
            parts.append(String(localized: "Terminal"))
            if !program.isEmpty { parts.append(program) }
        case .unavailable:
            parts.append(String(localized: "Pane"))
        }
        if block.isFocused { parts.append(String(localized: "Focused")) }
        return parts.joined(separator: ", ")
    }

    private var accessibilityHint: Text {
        switch block.target {
        case .chat: Text("Opens the chat.")
        case .terminal: Text("Opens the terminal.")
        case nil: Text("Can’t be opened.")
        }
    }
}
