import Foundation
import Testing

/// 頂端不要遮罩(#682、spec #681,DESIGN.md「可讀性」):頂端的 scroll edge effect 只在共用頁面設定 `PageTopEdge.swift` 決定。
/// 各頁不直接寫 `scrollEdgeEffectHidden` 或 `topEdgeEffect`,一律套 `appPageTopEdge()` / `hidesTopEdgeEffect()`。
@Suite("頂端不要遮罩用法")
struct TopEdgeEffectUsageTests {
    static let sharedFile = "PageTopEdge.swift"

    @Test("scrollEdgeEffectHidden 與 topEdgeEffect 只出現在共用頁面設定")
    func onlyTheSharedSettingTouchesTopEdgeEffect() throws {
        for file in SourceScan.files(.features) where file.name != Self.sharedFile {
            #expect(!file.contains("*scrollEdgeEffectHidden*"), "\(file.name) 不要直接關 scroll edge effect,改用 appPageTopEdge()")
            #expect(!file.contains("*topEdgeEffect*"), "\(file.name) 不要直接設 topEdgeEffect,改用 hidesTopEdgeEffect()")
        }
        let shared = try SourceScan.file(Self.sharedFile)
        #expect(shared.contains("scrollEdgeEffectHidden(true, for: .top)"))
        #expect(shared.contains("topEdgeEffect.isHidden"))
        #expect(!shared.contains("*bottomEdgeEffect*") && !shared.contains("for: .bottom"), "底部的效果不動")
    }

    @Test("聊天畫面與聊天列表套用共用設定")
    func conversationAppliesIt() throws {
        #expect(try SourceScan.file("ConversationView.swift").contains(".appPageTopEdge()"))
        #expect(try SourceScan.file("ChatListView.swift").contains("hidesTopEdgeEffect()"))
    }

    @Test("減少透明度時狀態列改不透明的系統底色")
    func reducedTransparencyIsOpaque() throws {
        let shared = try SourceScan.file(Self.sharedFile)
        #expect(shared.contains("accessibilityReduceTransparency"))
        #expect(shared.contains("systemBackground"))
    }

    // MARK: 全 app(#683)

    /// 有垂直捲動容器、但刻意不套共用設定的檔案與原因。
    static let exemptions: [String: String] = [
        "PaneTerminalView.swift": "Pane 終端機是 SwiftTerm 的畫面,不是捲動內容疊在導覽列下;維持原樣,只有橫向捲動的小元件",
        "ShellRunView.swift": "登入 Shell 同為終端機畫面,維持原樣;只有橫向捲動的按鍵列",
        "NeedsYouCard.swift": "輸入列上方的浮動卡片內的小捲動區,不是頁面",
        "SlashMenuView.swift": "輸入列上方的 slash 浮動面板,不是頁面",
        "MarkdownView.swift": "訊息內的橫向捲動(程式碼、表格),不是頁面",
        "BlockedPromptView.swift": "訊息內的橫向捲動,不是頁面",
        "TerminalStatusBarView.swift": "終端機底部狀態列展開卡片內的小捲動區(#931),不是頁面",
    ]

    static let applyMarkers = [".appPageTopEdge()", ".appScrollTopEdge()", ".appGroupedList()", ".appSheetList()", "hidesTopEdgeEffect()"]

    /// 去掉註解、字串與橫向的 ScrollView 後,是否還有垂直捲動容器(List／Form／ScrollView 建立、UICollectionView 建立)。
    static func hasVerticalScroller(_ file: SourceFile) -> Bool {
        !file.all.matches(where: { tokens, index in
            let token = tokens[index]
            guard token.kind == .identifier, index + 1 < tokens.count else { return false }
            let next = tokens[index + 1].text
            if ["List", "Form"].contains(token.text) { return next == "(" || next == "{" }
            if token.text == "ScrollView" {
                if next == "(" { return !(index + 3 < tokens.count && tokens[index + 2].text == "." && tokens[index + 3].text == "horizontal") }
                return next == "{"
            }
            return token.text == "UICollectionView" && next == "(" && index + 2 < tokens.count && tokens[index + 2].text == "frame"
        }).isEmpty
    }

    static func appliesTopEdge(_ file: SourceFile) -> Bool {
        applyMarkers.contains { file.contains($0) }
    }

    @Test("有垂直捲動容器的頁面都套用共用的頂端設定,例外附原因")
    func everyScrollingPageApplies() {
        for file in SourceScan.files(.features) where file.name != Self.sharedFile {
            guard Self.hasVerticalScroller(file), Self.exemptions[file.name] == nil else { continue }
            #expect(Self.appliesTopEdge(file), "\(file.name) 有捲動容器卻沒套用頂端設定(appPageTopEdge／appScrollTopEdge／appGroupedList／appSheetList)")
        }
    }

    @Test("掃描:垂直捲動容器的判斷略過橫向 ScrollView、註解與字串")
    func verticalScrollerDetection() {
        func scroller(_ text: String) -> Bool { Self.hasVerticalScroller(SourceFile(name: "S.swift", text: text)) }
        #expect(scroller("var body: some View { List { Row() } }"))
        #expect(scroller("ScrollView { Row() }"))
        #expect(scroller("Form {}"))
        #expect(scroller("let v = UICollectionView(frame: .zero, collectionViewLayout: l)"))
        #expect(!scroller("ScrollView(.horizontal, showsIndicators: false) { Row() }"))
        #expect(!scroller("// List { }\nlet s = \"ScrollView {\""))
    }

    @Test("例外清單只列真的存在且確實不套用的檔案")
    func exemptionsAreHonest() throws {
        for (name, reason) in Self.exemptions {
            let file = try SourceScan.file(name)
            #expect(!reason.isEmpty)
            #expect(!Self.appliesTopEdge(file), "\(name) 已套用,不必列例外")
        }
    }

    @Test("appGroupedList 與 appSheetList 帶頂端設定,不能被繞過")
    func listModifiersCarryTheSetting() throws {
        let surface = try SourceScan.file("AppSurface.swift")
        let grouped = try #require(surface.declaration("func", "appGroupedList"))
        #expect(grouped.contains("appPageTopEdge()"))
        let sheet = try #require(surface.declaration("func", "appSheetList"))
        #expect(sheet.contains("appScrollTopEdge()"))
    }

    @Test("共用頁面設定提供 sheet 用的只關捲動效果版本")
    func sharedSettingHasScrollOnlyVariant() throws {
        #expect(try SourceScan.file(Self.sharedFile).contains("func appScrollTopEdge()"))
    }

    @Test("狀態列淡模糊是 UIKit 視圖,不是 accessibility 元素、忽略外層套下來的 identifier")
    func fadeDoesNotInheritIdentifiers() throws {
        let shared = try SourceScan.file(Self.sharedFile)
        let fade = try #require(shared.declaration("class", "TopFadeView"))
        #expect(fade.contains("override var accessibilityIdentifier"), "淡模糊要忽略外層的 identifier,否則 UI 測試會找到兩個同名元素")
        #expect(fade.contains("override var isAccessibilityElement"))
        #expect(!shared.contains(".fill(.ultraThinMaterial)"), "不要改回 SwiftUI 的 material 矩形:它會繼承頁面的 identifier")
    }
}
