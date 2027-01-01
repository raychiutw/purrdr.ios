import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 聊天與終端機互切的頂列按鈕(#919):聊天頂列是「終端機」、終端機畫面頂列是「聊天」。
public struct PaneSwitchButton: View {
    let target: PaneSwitchTarget
    let action: () -> Void

    public init(_ target: PaneSwitchTarget, action: @escaping () -> Void) {
        self.target = target
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Label {
                Text(target.title)
            } icon: {
                Image(symbolName: target.symbol)
            }
        }
        .iconMonochrome()
        .accessibilityIdentifier(target.identifier)
    }
}

#if canImport(UIKit)
import SwiftTerm
import UIKit
import UniformTypeIdentifiers

/// Pane 終端機。
public typealias PaneTerminalView = TerminalSessionView

/// 終端機畫面(DESIGN.md「終端機」):全螢幕深色、標題下有狀態點與文字、底部是單一玻璃容器的按鍵列。
/// Pane 終端機(`PaneTerminalModel`)與登入 Shell(`LoginShellModel`)共用。
///
/// 終端機模擬器(SwiftTerm)只負責畫面;鍵盤輸入由 Purrdr 的輸入元件接管(#136),
/// 輸入、按鍵列、貼上、滑動都經過 model(Pane 終端機變成 herdr 的訊息，登入 Shell 直接寫進 PTY)。
public struct TerminalSessionView: View {
    let model: any TerminalSessionModel
    /// 登入 Shell 的主機挑選鈕(#245);Pane 終端機沒有。
    let hostPicker: HostPickerModel?
    /// 從聊天進來(同一頁的終端機模式,#1193)時切回聊天模式的動作;沒有對話的終端機(登入 Shell、單純的終端機 Pane)是 `nil`,
    /// 維持原本的頂列(標題、主機鈕、字級、關閉)。有值時頂列沒有標題與副標題,右上只有「聊天」與字級。
    let openChat: (() -> Void)?
    /// 從聊天進來時右上的 Context 用量環(#1500,與聊天頂列同一個元件與資料來源,點了開同一個用量 sheet);其他終端機沒有。
    let usageRing: UsageRingData?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var screen = TerminalScreenHandle()
    @State private var isOnScreen = false
    /// Duo 折疊切分(#69)與按鍵列高度:放在外層,按鍵列隨鍵盤出現與收起時不歸零。
    @State private var foldSplit: TerminalKeyBarFoldSplit?
    @State private var keyBarHeight: Double = 0
    @State private var clipboardRequests = ClipboardWriteRequests()
    /// 手動關閉登入 Shell 的確認(主機服務持有的 shell 才有關閉鈕)。
    @State private var confirmsClose = false
    /// 使用者選的 16 色配色(#1506):與設定頁同一個 key,選了立即套用到開著的終端機;Pane 終端機與登入 Shell 共用。
    @AppStorage(TerminalColorPreference.storageKey) private var colorSchemeID = TerminalColorScheme.defaultID
    private var terminalColors: TerminalColorScheme { TerminalColorScheme.scheme(for: colorSchemeID) }
    @Environment(\.paneWindowTitle) private var paneWindowTitle

    public init(
        model: any TerminalSessionModel, hostPicker: HostPickerModel? = nil, openChat: (() -> Void)? = nil
    ) {
        self.init(model: model, hostPicker: hostPicker, openChat: openChat, usageRing: nil)
    }

    /// 從聊天進來時多帶 Context 用量環的資料(#1500);只在模組內用。
    init(
        model: any TerminalSessionModel, hostPicker: HostPickerModel? = nil, openChat: (() -> Void)? = nil,
        usageRing: UsageRingData?
    ) {
        self.usageRing = usageRing
        self.model = model
        self.hostPicker = hostPicker
        self.openChat = openChat
    }

    /// 往上捲時是否隱藏導覽列(`NavigationBarHiding`):Pane 終端機與登入 Shell 一致(#1110)。
    private var hidesNavigationBar: Bool { (model as? any NavigationBarHiding)?.hidesNavigationBar ?? false }

    /// 離開最新時才有「回到最新」(#922、#1110):Pane 終端機與登入 Shell 都有(`LatestJumping`)。
    private var latestJumper: (any LatestJumping)? { model as? any LatestJumping }

    public var body: some View {
        terminalContent
            .modifier(ClipboardRequestAlert(requests: clipboardRequests))
            .sheet(item: $screen.selectTextRequest) { request in
                if let source = model as? any TerminalTextSelecting {
                    SelectTextView(model: SelectableTextModel(source: source, localRows: { request.localRows }))
                        .interruptionTask()
                }
            }
            .modifier(TerminalLifecycle(model: model, isOnScreen: $isOnScreen))
            // confirmationDialog:anchor 原因:由導覽列的「關閉」按鈕(terminal.close)觸發,不是畫面內的 Button,掛在這個畫面上
            .confirmationDialog("Close this terminal?", isPresented: $confirmsClose, titleVisibility: .visible) {
                Button("Close Terminal", role: .destructive) { model.closeSession() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Anything still running in it will stop.")
            }
    }

    /// 按鍵列常駐(#991):鍵盤升起或收起都顯示,最右邊的鍵盤鈕升起或收起鍵盤。
    /// 鍵盤升降不改格數的終端機(Pane)用蓋的,會跟著容器改格數的(登入 Shell)用排的。
    private var keyBarPlacement: TerminalKeyBarPlacement { TerminalKeyBarPlacement(resizesWithKeyboard: model.resizesWithKeyboard) }

    /// 終端機畫面與導覽列(拆出 body,避免型別推斷逾時)。
    private var terminalContent: some View {
        VStack(spacing: 0) {
            if let notice = model.notice {
                // 純告知不彈 alert(#625):貼上失敗等直接顯示在終端機上方。
                HStack {
                    ErrorLabel(notice.text, area: "PaneTerminal", error: notice.descriptor)
                    Spacer(minLength: 8)
                    Button("Dismiss") { model.notice = nil }
                        .buttonStyle(.borderless)
                }
                .font(.footnote)
                .padding(.horizontal)
                .padding(.vertical, 6)
                .accessibilityIdentifier("terminal.notice")
            }
            if let banner = model.bannerText {
                TerminalBanner(text: banner, model: model)
            }
            TerminalScreen(model: model, handle: screen, clipboardRequests: clipboardRequests, colors: terminalColors,
                           obscuredBottom: keyBarPlacement.obscuredBottom(keyBarHeight: keyBarHeight),
                           hiddenBottomRows: (model as? any StatusBarHosting)?.hiddenBottomRows ?? 0)
                .padding(.horizontal, TerminalScreenLayout.horizontalInset)
            // 登入 Shell 的格數本來就跟容器(鍵盤)走,按鍵列留在版面裡(不蓋住最底列的游標)。
            if keyBarPlacement == .inLayout {
                TerminalKeyBar(model: model, screen: screen, foldSplit: $foldSplit)
            }
        }
        // Pane 終端機:按鍵列常駐(#991),蓋在終端機底部、不佔容器高度(#921)——外接鍵盤時系統不發 keyboardWillShow,
        // 容器若少一條按鍵列,格數會變、改到 Pane 尺寸。蓋住的高度交給終端機,游標被蓋住時上移到可見(鍵盤收起時也一樣)。
        .overlay(alignment: .bottom) {
            // 狀態列(#931)在按鍵列上方、同一個蓋在底部的容器:展開時把內容往上推(游標被蓋住就上移),不改格數。
            VStack(spacing: 0) {
                if let host = model as? any StatusBarHosting, let bar = host.statusBar {
                    TerminalStatusBarView(bar: bar, isExpanded: host.isStatusBarExpanded) { host.toggleStatusBar() }
                }
                if keyBarPlacement == .overlay {
                    TerminalKeyBar(model: model, screen: screen, foldSplit: $foldSplit)
                }
            }
            .onGeometryChange(for: Double.self, of: { Double($0.size.height) }) { keyBarHeight = $0 }
        }
        // 回到最新(#922):與聊天同一個元件與相對位置——內容底部正中、輸入區(按鍵列)上方。
        // Pane 的按鍵列是蓋上去的,所以墊高它的高度;登入 Shell 的按鍵列在版面裡,不需要墊(`keyBarHeight` 為 0)。
        .overlay(alignment: .bottom) {
            if let jumper = latestJumper, jumper.isAwayFromLatest {
                JumpToLatestButton(identifier: "terminal.jumpToLatest") { jumper.jumpToLatest() }
                    .padding(.bottom, keyBarHeight)
            }
        }
        // 已到最早的記錄(#1377):本機 scrollback 捲到最頂時,頂端浮一行說明(不可點,不擋捲動),讓使用者知道這是盡頭、不是壞掉。
        .overlay(alignment: .top) {
            if let earliest = model as? any EarliestHistoryReporting, earliest.reachedEarliestHistory {
                Text("Reached the earliest saved history")
                    .font(.footnote)
                    .foregroundStyle(SwiftUI.Color(terminalColors.foreground))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    // 終端機貼著文字,玻璃會讓後面的字透出來(同按鍵列的考量,#921):用終端機自己的底色、略透明。
                    .background(SwiftUI.Color(terminalColors.background).opacity(0.92), in: Capsule())
                    .overlay(Capsule().strokeBorder(SwiftUI.Color(terminalColors.foreground).opacity(0.3), lineWidth: 1))
                    .padding(.top, 8)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("terminal.earliestHistory")
            }
        }
        .background(SwiftUI.Color(terminalColors.background))
        .environment(\.colorScheme, terminalColors.appearance)
        // 從聊天進來(終端機模式)頂列沒有標題與副標題(#1193);其他終端機用系統標題(#621),連線狀態當副標題。
        .modifier(TerminalNavigationTitle(isChatMode: openChat != nil, title: paneWindowTitle ?? model.title, connectionText: model.statusText))
        // 往上捲時用系統的方式隱藏導覽列,點一下或捲回最底恢復;減少動態效果時直接切換(#920)。
        .toolbarVisibility(hidesNavigationBar ? .hidden : .automatic, for: .navigationBar)
        .animation(reduceMotion ? nil : .default, value: hidesNavigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let openChat {
                    // 從聊天進來:右上是 Context 用量環、「聊天」與字級(#1193、#1500)。
                    if let usageRing { UsageRingButton(data: usageRing) }
                    PaneSwitchButton(.chat, action: openChat)
                    FontSizeMenu(model: model)
                } else {
                    if let hostPicker { HostMenuButton(model: hostPicker, identifier: "loginShell.host") }
                    FontSizeMenu(model: model)
                    if model.canCloseSession {
                        Button { confirmsClose = true } label: { Image(systemName: "xmark.circle") }
                            .iconMonochrome()
                            .accessibilityLabel("Close Terminal")
                            .accessibilityIdentifier("terminal.close")
                    }
                }
            }
        }
        .toolbarBackground(.visible, for: .navigationBar)
        // 導覽列(含系統返回鈕與工具列按鈕)跟配色走:`environment(\.colorScheme)` 只影響內容,不影響導覽列,
        // 所以另用 `toolbarColorScheme` 讓淺色配色得到淺色導覽列、App 外觀是深色時也不會白字配淺底。
        .toolbarColorScheme(terminalColors.appearance, for: .navigationBar)
    }
}

/// 終端機頂列的標題:從聊天進來(`isChatMode`)沒有標題與副標題(#1193;標題文字仍設給 VoiceOver),
/// 否則是系統標題加連線狀態副標題(#621)。
struct TerminalNavigationTitle: ViewModifier {
    let isChatMode: Bool
    let title: String
    let connectionText: String

    /// 不分支:來源關閉或重開時 `isChatMode` 會翻轉,分支會讓終端機畫面重建(#1607)。
    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationSubtitle(isChatMode ? "" : connectionText)
            .navigationBarTitleDisplayMode(.inline)
            .hidesNavigationTitle(when: isChatMode)
    }
}

/// 只在畫面顯示時持有 Pane 的尺寸(#357):離開畫面、進背景或鎖定立刻放開控制(電腦上的 Pane 還原成原尺寸),
/// 回到畫面再以手機的格數重新接上。接上後不自動取得焦點(#918):進來多半只是要看,
/// 點終端機(SwiftTerm 的點擊交給輸入元件)或鍵盤鈕才升起鍵盤。
private struct TerminalLifecycle: ViewModifier {
    let model: any TerminalSessionModel
    @Binding var isOnScreen: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background: BackgroundRelease.hangUp(model)
                case .active: if isOnScreen { model.resume() }
                default: break
                }
            }
            .task(id: scenePhase == .active) {
                guard scenePhase == .active else { return }
                await (model as? any SourceTerminal)?.watchSourceAgent()
            }
            .onAppear {
                isOnScreen = true
                if scenePhase == .active { model.resume() }
            }
            .onDisappear {
                isOnScreen = false
                BackgroundRelease.hangUp(model)
            }
    }
}

/// 主機經 OSC 52 要寫剪貼簿時的確認提示(#578):允許才寫，拒絕或關掉就不寫。
private struct ClipboardRequestAlert: ViewModifier {
    let requests: ClipboardWriteRequests

    func body(content: Content) -> some View {
        content.alert("Copy to Clipboard?", isPresented: isPresented) {
            Button("Allow") { requests.allow() }
            Button("Don’t Allow", role: .cancel) { requests.deny() }
        } message: {
            Text("The host wants to copy text to the clipboard.")
        }
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { requests.hasPendingRequest }, set: { [requests] isShown in if !isShown { requests.deny() } })
    }
}

/// 放開控制要在 App 被系統凍結前送出:進背景時向系統要一小段執行時間,等 release 送完再還給系統。
@MainActor
enum BackgroundRelease {
    /// 只在主執行緒讀寫,所以標 `@MainActor`(自動是 Sendable)。
    @MainActor private final class Token {
        var identifier = UIBackgroundTaskIdentifier.invalid
    }

    static func hangUp(_ model: any TerminalSessionModel) {
        let token = Token()
        token.identifier = UIApplication.shared.beginBackgroundTask(withName: "terminal.release") {
            MainActor.assumeIsolated { end(token) }
        }
        model.hangUp()
        Task { @MainActor in
            // 只留必要的收尾時間(#498):送不出去不撐到 background task 到期。
            await BackgroundReleaseWait.wait(for: { await model.released() })
            end(token)
        }
    }

    private static func end(_ token: Token) {
        guard token.identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(token.identifier)
        token.identifier = .invalid
    }
}

/// 主機經 OSC 52 要寫剪貼簿的待確認請求(#578);邏輯在核心的 `ClipboardWriteGate`。
@MainActor
@Observable
final class ClipboardWriteRequests {
    private var gate = ClipboardWriteGate()

    var hasPendingRequest: Bool { gate.hasPendingRequest }

    func receive(_ content: Data) { gate.receive(content) }
    func allow() { gate.allow(into: LocalOnlyClipboard()) }
    func deny() { gate.deny() }
}

/// 只寫這支手機的剪貼簿,不經通用剪貼簿同步到 Mac 或其他裝置。
struct LocalOnlyClipboard: LocalClipboardWriting {
    func write(_ text: String) {
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
    }
}

struct TerminalBanner: View {
    let text: String
    let model: any TerminalSessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    message
                    Spacer(minLength: 8)
                    action
                }
                VStack(alignment: .leading, spacing: 8) {
                    message
                    action
                }
            }
            openShellRows
            if let details = model.bannerDetails {
                // 進階資訊預設收起(HIG Disclosure):主機回的原始訊息,點開才看。
                DisclosureGroup {
                    Text(verbatim: details)
                        .font(.purrdr(.command))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("terminal.banner.details")
                } label: {
                    Text("Details")
                        .accessibilityIdentifier("terminal.banner.detailsToggle")
                }
                .font(.footnote) // help:exempt 進階資訊的標籤,非說明
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.surfaceMark(.bar))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("terminal.banner")
    }

    /// 撞到終端機數量上限時,列出主機上還開著的,每個一顆「Close」(#1071)。
    @ViewBuilder
    private var openShellRows: some View {
        ForEach(Array(model.openShells.enumerated()), id: \.element.id) { index, shell in
            HStack {
                Text("Terminal \(index + 1)")
                    .font(.subheadline)
                Spacer(minLength: 8)
                Button("Close") { model.closeOpenShell(id: shell.id) }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("terminal.openShell.close.\(shell.id)")
            }
        }
    }

    private var message: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.palette(.ink))
    }

    @ViewBuilder
    private var action: some View {
        if model.canTakeOver {
            Button("Take Over") { model.takeOver() }
                .primaryInlineButton(size: .compact)
                .accessibilityIdentifier("terminal.takeOver")
        } else if model.canReconnect {
            Button("Reconnect") { model.reconnect() }
                .primaryInlineButton(size: .compact)
                .accessibilityIdentifier("terminal.reconnect")
        }
    }
}

struct FontSizeMenu: View {
    let model: any TerminalSessionModel

    var body: some View {
        Menu {
            Section(Self.levelTitle(model.fontSize)) {
                Button("Larger Text", systemImage: "textformat.size.larger") { model.adjustFontSize(by: 1) }
                    .disabled(model.fontSize >= TerminalFontSize.range.upperBound)
                Button("Smaller Text", systemImage: "textformat.size.smaller") { model.adjustFontSize(by: -1) }
                    .disabled(model.fontSize <= TerminalFontSize.range.lowerBound)
                // 系統的勾選項:目前就是預設大小時打勾,按下去回到預設(#998)。
                Toggle("Default Size", systemImage: "arrow.counterclockwise", isOn: Binding(
                    get: { model.isDefaultFontSize },
                    set: { _ in model.resetFontSize() }))
            }
            // 有可隱藏的 CLI 狀態列才有(舊主機、非 Claude Code 沒有):預設隱藏,存這支裝置(#1378)。
            if let host = model as? any StatusBarHosting, host.offersHidingCLIStatusBar {
                Section("Terminal Display") {
                    Toggle("Hide Claude Code Status Bar", systemImage: "rectangle.bottomthird.inset.filled", isOn: Binding(
                        get: { host.hidesCLIStatusBar },
                        set: { host.setHidesCLIStatusBar($0) }))
                        .accessibilityIdentifier("terminal.hideCLIStatusBar")
                }
            }
        } label: {
            // 文字「Aa」(#991):交給系統工具列決定字型與按鈕尺寸(不設 frame、不設 font),
            // 與同一組的電腦圖示、聊天鈕同一種系統按鈕外觀。VoiceOver 念 Text Size。
            Text(verbatim: "Aa")
                .accessibilityLabel("Text Size")
        }
        // 選單裡的勾選項用系統樣式:全 app 的開關樣式(`appContainer`)在選單裡的行為沒有保證。
        .toggleStyle(.automatic)
        .accessibilityIdentifier("terminal.fontSize")
    }

    /// 選單區段標題:目前字級(點數取整)。
    static func levelTitle(_ size: Double) -> String {
        String(localized: "Current: \(Int(size.rounded())) pt")
    }
}

// MARK: - 按鍵列

/// 按鍵列：不透明底加上緣分隔線、實心按鍵(#921,不用玻璃)。左邊可橫捲的按鍵，Esc、Tab、Ctrl、Alt 排最前面，
/// 最窄的寬度也不用捲就看得到;列尾固定「貼上」與「收起鍵盤」兩顆鈕。
struct TerminalKeyBar: View {
    let model: any TerminalSessionModel
    let screen: TerminalScreenHandle

    /// 按鍵列的全部按鍵:修飾鍵(Ctrl、Alt、Shift)由 `TerminalKeyBarRules.modifierKeys` 產生。順序:esc、tab、enter(常用的靠前,不必捲就按得到)、ctrl/alt/shift、方向鍵…;修飾鍵插在 Enter 之後(index 3)。
    static let keys: [BarKey] = {
        var keys = fixedKeys
        keys.insert(contentsOf: TerminalKeyBarRules.modifierKeys.map {
            BarKey(id: $0.id, title: $0.title, label: $0.label, modifier: $0.modifier)
        }, at: 3)
        return keys
    }()

    private static let fixedKeys: [BarKey] = [
        BarKey(id: "esc", title: "esc", label: String(localized: "Escape"), key: .escape),
        BarKey(id: "tab", title: "tab", label: String(localized: "Tab"), key: .tab),
        BarKey(id: "enter", symbol: "return", label: String(localized: "Return"), key: .enter),
        BarKey(id: "left", symbol: "arrow.left", label: String(localized: "Left Arrow"), key: .left, repeatsWhenHeld: true),
        BarKey(id: "down", symbol: "arrow.down", label: String(localized: "Down Arrow"), key: .down, repeatsWhenHeld: true),
        BarKey(id: "up", symbol: "arrow.up", label: String(localized: "Up Arrow"), key: .up, repeatsWhenHeld: true),
        BarKey(id: "right", symbol: "arrow.right", label: String(localized: "Right Arrow"), key: .right, repeatsWhenHeld: true),
        BarKey(id: "slash", title: "/", label: String(localized: "Slash"), key: .character("/")),
        BarKey(id: "hyphen", title: "-", label: String(localized: "Hyphen"), key: .character("-")),
        BarKey(id: "pipe", title: "|", label: String(localized: "Vertical Bar"), key: .character("|")),
        BarKey(id: "tilde", title: "~", label: String(localized: "Tilde"), key: .character("~")),
        BarKey(id: "home", title: "home", label: String(localized: "Home"), key: .home),
        BarKey(id: "end", title: "end", label: String(localized: "End"), key: .end),
    ]

    /// iPhone Duo 直向折疊穿過按鍵列時的切分(#69);其他裝置與全開時是 `nil`。
    @Binding var foldSplit: TerminalKeyBarFoldSplit?

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if let foldSplit {
                HStack(spacing: 0) {
                    HStack(spacing: 0) {
                        keyScroller
                    }
                    .padding(.horizontal, 6)
                    .padding(.leading, 8)
                    .frame(width: foldSplit.leadingWidth)
                    SwiftUI.Color.clear
                        .frame(width: foldSplit.gapWidth)
                        .accessibilityHidden(true)
                    HStack(spacing: 0) {
                        actionKeys
                    }
                    .padding(.horizontal, 6)
                    .padding(.trailing, 8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.vertical, 6)
            } else {
                HStack(spacing: 0) {
                    keyScroller
                    Divider().frame(height: 28)
                    actionKeys
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
        }
        // 不透明底(#921):後方終端機文字不透出;不用玻璃。
        .background(.surfaceMark(.bar))
        .background {
            // iOS 27.0 SDK(SwiftUI 8.0.84)沒有 `reservedRegions`,同一版編譯器分不出 SDK,所以以 SwiftUI 模組版本判斷。
            #if !os(iOS) || canImport(SwiftUI, _version: 8.0.85)
            if #available(iOS 27.1, *) {
                // 只取作用中的折疊區：全開時不留空，折疊時才小幅移開按鍵(HIG Designing for iPhone Duo)。
                GeometryReader { proxy in
                    let measuredSplit = TerminalKeyBarFoldSplit(
                        barWidth: proxy.size.width,
                        divisionFrames: proxy.reservedRegions(kind: .division).map(\.frame)
                    )
                    SwiftUI.Color.clear.onChange(of: measuredSplit, initial: true) { _, newSplit in
                        foldSplit = newSplit
                    }
                }
            }
            #endif
        }
    }

    /// 每顆鍵等寬、可視寬度剛好放得下整數顆(#1504):捲動區在貼上鍵旁不再露出被切半的鍵(原本 alt 只剩「al」)。
    /// 單顆鍵的基準寬度(最寬的 shift)跟字級縮放,字級大時一次看到的鍵變少、靠捲動。
    @ScaledMetric(relativeTo: .subheadline) private var keyUnitWidth: CGFloat = 62
    @State private var scrollerWidth: CGFloat = 0

    private var keyWidth: CGFloat? {
        TerminalKeyBarLayout.cellWidth(scrollerWidth: scrollerWidth, unitWidth: keyUnitWidth)
    }

    private var keyScroller: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Self.keys) { key in
                    BarKeyButton(key: key, model: model, screen: screen, width: keyWidth)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.width } action: { _, width in scrollerWidth = width }
    }

    @ViewBuilder
    private var actionKeys: some View {
        PasteKey(model: model, screen: screen)
        KeyboardToggle(screen: screen, isInteractive: model.isInteractive)
    }
}

struct BarKey: Identifiable {
    var id: String
    var title: String?
    var symbol: String?
    var label: String
    var key: TerminalKey?
    var modifier: TerminalModifiers?
    /// 長按連續送出(方向鍵,#897)。
    var repeatsWhenHeld: Bool

    init(id: String, title: String? = nil, symbol: String? = nil, label: String,
         key: TerminalKey? = nil, modifier: TerminalModifiers? = nil, repeatsWhenHeld: Bool = false) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.label = label
        self.key = key
        self.modifier = modifier
        self.repeatsWhenHeld = repeatsWhenHeld
    }
}

struct BarKeyButton: View {
    let key: BarKey
    let model: any TerminalSessionModel
    let screen: TerminalScreenHandle
    /// 按鍵列給的等寬寬度;`nil`(還沒量到)時退回最小 44pt。
    var width: CGFloat?

    @State private var repeatTask: Task<Void, Never>?
    /// 長按已經送過了:放開時那次點擊不再多送一次。
    @State private var didRepeat = false
    @Environment(\.scenePhase) private var scenePhase

    private var isLocked: Bool { key.modifier.map(model.modifiers.contains) ?? false }

    var body: some View {
        Button {
            if didRepeat {
                didRepeat = false
                return
            }
            if let modifier = key.modifier {
                model.toggle(modifier)
            } else if let terminalKey = key.key {
                screen.pressKeyBarKey(terminalKey)
            }
        } label: {
            Group {
                if let symbol = key.symbol {
                    Image(systemName: symbol)
                } else {
                    // 鎖定時同時有底色與「•」標示，不只靠顏色(DESIGN.md)。
                    Text((key.title ?? "") + (isLocked ? "•" : ""))
                }
            }
            .font(.purrdr(.inlineCode(of: .subheadline)).weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 2)
            .frame(minWidth: 44, minHeight: 44)
            .frame(width: width.map { max($0 - TerminalKeyBarLayout.keyOuterInset * 2, 44) })
            .contentShape(.rect)
        }
        .buttonStyle(TerminalKeyButtonStyle(isLocked: isLocked, onPressChange: key.repeatsWhenHeld ? { pressing in
            if pressing { startRepeating() } else { stopRepeating() }
        } : nil))
        .disabled(!TerminalKeyBarState.isEnabled(isInteractive: model.isInteractive))
        .accessibilityLabel(key.label)
        .accessibilityValue(key.modifier == nil ? "" : (isLocked ? "Locked" : "Off"))
        .accessibilityAddTraits(isLocked ? .isSelected : [])
        .accessibilityIdentifier("terminal.key.\(key.id)")
        .onDisappear { stopRepeating() }
        // 進背景不繼續連發(主執行緒更新規則,見 `ChatListViewController.scheduleStateReports` 的註解,#492)。
        .onChange(of: scenePhase) { _, phase in if phase != .active { stopRepeating() } }
    }

    /// 方向鍵長按 0.4 秒後開始連續送出(之後每 0.1 秒,節奏在核心 `KeyRepeatPolicy`),放開即停(#897)。
    /// 以按鈕的按下狀態(`ButtonStyleConfiguration.isPressed`)驅動,**不加額外手勢**(#1119):
    /// 之前的「長按接零距離拖曳」手勢在手指慢拖時搶走觸控,從方向鍵起手的左右滑會卡住不捲;
    /// 按鈕的觸控在 ScrollView 開始捲動時會被取消(isPressed 回 false),所以捲動不受影響、連發也會停。
    private func startRepeating() {
        guard key.repeatsWhenHeld, let terminalKey = key.key,
              TerminalKeyBarState.isEnabled(isInteractive: model.isInteractive) else { return }
        guard repeatTask == nil else { return }
        let screen = screen
        let policy = KeyRepeatPolicy(initialDelay: .zero, interval: KeyRepeatPolicy.standard.interval)
        repeatTask = Task {
            // 按住滿初始延遲才算長按;之前放開(或被捲動取消)就不連發,也不吃掉放開時的那次點擊。
            do { try await Sleeping.task(KeyRepeatPolicy.standard.initialDelay) } catch { return }
            guard !Task.isCancelled else { return }
            didRepeat = true
            // 每次送出前再確認還能輸入(唯讀、斷線就停),不只靠放開或畫面消失取消(#1121)。
            await KeyRepeat.run(policy: policy, sleep: Sleeping.task, isActive: { TerminalKeyBarState.isEnabled(isInteractive: model.isInteractive) }) {
                screen.pressKeyBarKey(terminalKey)
            }
        }
    }

    private func stopRepeating() {
        repeatTask?.cancel()
        repeatTask = nil
        guard didRepeat else { return }
        // 放開時 Button 可能接著送出一次點擊:晚一個回合才清掉旗標,讓那次點擊被略過。
        Task { didRepeat = false }
    }
}

/// 貼上剪貼簿文字(可能觸發系統的「允許貼上」)。不用 `PasteButton`:它的點擊範圍撐不到 44×44 pt。
struct PasteKey: View {
    let model: any TerminalSessionModel
    let screen: TerminalScreenHandle

    var body: some View {
        Button {
            if let text = UIPasteboard.general.string { screen.paste(text) }
        } label: {
            Image(systemName: "doc.on.clipboard")
                .font(.body)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(TerminalKeyButtonStyle(isLocked: false))
        .disabled(!TerminalKeyBarState.isEnabled(isInteractive: model.isInteractive))
        .accessibilityLabel("Paste")
        .accessibilityIdentifier("terminal.key.paste")
    }
}

struct KeyboardToggle: View {
    let screen: TerminalScreenHandle
    /// 唯讀或沒連上時不能輸入(`PaneTerminalModel.isInteractive`)。
    let isInteractive: Bool

    var body: some View {
        Button {
            screen.toggleKeyboard()
        } label: {
            Image(systemName: screen.hasInputFocus ? "keyboard.chevron.compact.down" : "keyboard")
                .font(.body)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(TerminalKeyButtonStyle(isLocked: false))
        // 按鍵列常駐(#991):唯讀(或沒連上)時與其他鍵一起停用,不另設特例。
        .disabled(!TerminalKeyBarState.isEnabled(isInteractive: isInteractive))
        .accessibilityLabel(screen.hasInputFocus ? "Hide Keyboard" : "Show Keyboard")
        .accessibilityIdentifier("terminal.key.keyboard")
    }
}

/// 按鍵列的鍵：停用變暗、按下有底、鎖定用中性填色(`TerminalKeyAppearance`)。終端機強制深色，主要色即白字。
struct TerminalKeyButtonStyle: ButtonStyle {
    let isLocked: Bool
    /// 按下狀態改變時通知(方向鍵長按連發用,#1119)。
    var onPressChange: ((Bool) -> Void)?

    func makeBody(configuration: Configuration) -> some View {
        KeyBody(configuration: configuration, isLocked: isLocked, onPressChange: onPressChange)
    }

    private struct KeyBody: View {
        let configuration: ButtonStyleConfiguration
        let isLocked: Bool
        let onPressChange: ((Bool) -> Void)?
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let appearance = TerminalKeyAppearance(isLocked: isLocked, isEnabled: isEnabled, isPressed: configuration.isPressed)
            configuration.label
                .foregroundStyle(appearance.text == .normal ? Color.palette(.ink) : .palette(.terminalKeyInkDimmed))
                .background(fillStyle(appearance.fill), in: .capsule)
                // 相鄰的鍵不黏在一起。
                .padding(TerminalKeyBarLayout.keyOuterInset)
                .onChange(of: configuration.isPressed) { _, pressing in onPressChange?(pressing) }
        }

        private func fillStyle(_ fill: TerminalKeyAppearance.Fill) -> AnyShapeStyle {
            switch fill {
            // 實心(不透明)填色:鍵面不受後方影響。
            case .rest: AnyShapeStyle(.surfaceMark(.terminalKey))
            case .pressed: AnyShapeStyle(.surfaceMark(.terminalKeyPressed))
            case .locked: AnyShapeStyle(.surfaceMark(.terminalKeyLocked))
            case .lockedPressed: AnyShapeStyle(.surfaceMark(.terminalKeyLockedPressed))
            }
        }
    }
}

// MARK: - 終端機畫面

/// 「選取文字」頁的一次開啟(#896):`id` 讓每次長按都開新的一頁。
struct SelectTextRequest: Identifiable {
    let id = UUID()
    let localRows: [TerminalSoftWrap.Row]
}

/// 讓按鍵列操作終端機畫面的焦點與鍵盤。
@MainActor
@Observable
final class TerminalScreenHandle {
    fileprivate weak var screen: TerminalScreenContainer?
    /// 輸入元件有焦點(軟體鍵盤升起,或外接鍵盤時系統不升起鍵盤但焦點仍在)。
    private(set) var hasInputFocus = false
    /// 長按選單的「選取文字」(#896):設了就由外層開出文字頁;`localRows` 是開頁當下本機 buffer 的列(登入 Shell 與有本機歷史的 Pane)。
    var selectTextRequest: SelectTextRequest?

    func toggleKeyboard() {
        guard let input = screen?.textInput else { return }
        if input.isFirstResponder {
            _ = input.resignFirstResponder()
        } else {
            _ = input.becomeFirstResponder()
        }
    }

    /// 按鍵列的鍵經輸入元件送出(組字中先放棄組字)。
    func pressKeyBarKey(_ key: TerminalKey) {
        screen?.textInput.pressKeyBarKey(key)
    }

    /// 貼上經輸入元件送出(組字中先放棄組字)。
    func paste(_ text: String) {
        screen?.textInput.paste(text: text)
    }

    fileprivate func focusChanged(_ focused: Bool) {
        hasInputFocus = focused
    }
}

struct TerminalScreen: UIViewRepresentable {
    let model: any TerminalSessionModel
    let handle: TerminalScreenHandle
    let clipboardRequests: ClipboardWriteRequests
    /// 16 色、背景、前景(#1506)。
    let colors: TerminalColorScheme
    /// 蓋在終端機底部的按鍵列高度(#921):算游標可見區域時扣掉,不影響終端機本身的高度與格數。
    var obscuredBottom: Double = 0
    /// 手機上略過的最底列數(#1378,隱藏 CLI 狀態列):只在顯示上藏,不改終端機的格數。
    var hiddenBottomRows = 0
    /// 系統「粗體文字」:終端機字型是固定大小的等寬系統字(使用者用 `Aa` 調整),不會自動變粗，要自己跟著換(#35)。
    @Environment(\.legibilityWeight) private var legibilityWeight

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, clipboardRequests: clipboardRequests)
    }

    func makeUIView(context: Context) -> TerminalScreenContainer {
        let screen = TerminalScreenContainer(
            terminalView: PurrdrTerminalView(frame: .zero, font: Self.font(model.fontSize, bold: legibilityWeight == .bold))
        )
        let view = screen.terminalView
        view.terminalDelegate = context.coordinator
        // 按鍵列由 SwiftUI 畫(不透明底);SwiftTerm 自帶的 accessory 關掉。
        view.inputAccessoryView = nil
        Self.apply(colors, to: view)
        // Pane 終端機:主機認得重播時歷史在本機 scrollback(模擬器自己捲);不認得時 scrollback 是空的
        // (herdr 每次都重畫整個 viewport),滑動改送 terminal.scroll。登入 Shell 的 scrollback 一直在本機。
        // alternate screen 的程式(vim、less)自己處理捲動,滾輪送給程式(`usesRemoteScroll` 為真)。
        if let lines = model.scrollbackLines { view.getTerminal().changeScrollback(lines) }
        view.isScrollEnabled = !model.usesRemoteScroll
        view.accessibilityIdentifier = "terminal.screen"
        // Pane 終端機:鍵盤升降不改格數(Pane 的尺寸不為鍵盤改變),只捲到游標;登入 Shell 照舊跟著容器。
        screen.pinsAgainstKeyboard = !model.resizesWithKeyboard
        screen.textInput.onFocusChange = { [weak handle, weak view] focused in
            view?.getTerminal().setTerminalFocus(focused)
            view?.setNeedsDisplay()
            handle?.focusChanged(focused)
        }
        screen.textInput.onSend = { [model, weak view, weak screen] input in
            screen?.userTyped()
            switch input {
            case .bytes(let bytes): model.type(bytes)
            case .key(let key, let modifiers, let applicationCursor): model.press(key, adding: modifiers, applicationCursor: applicationCursor)
            case .paste(let text):
                let bracketed: Bool = model.reportedInputModes?.bracketedPaste ?? view?.bracketedPasteMode ?? false
                model.paste(text, bracketed: bracketed)
            }
        }
        // herdr 的串流不轉送終端機模式：Pane 終端機看不到，只有登入 Shell 讀模擬器。
        screen.textInput.programModes = { [model, weak view] in
            guard model.seesProgramModes, let view else { return .hiddenByHerdr }
            if let reported = model.reportedInputModes { return .hostReported(reported) }
            return view.visibleProgramModes
        }
        screen.textInput.onScrollPageLocally = { [weak view] direction in
            guard let view else { return }
            let rows = view.getTerminal().rows
            if direction == .up {
                view.scrollUp(lines: rows)
            } else {
                view.scrollDown(lines: rows)
            }
        }
        screen.textInput.onSendPageKeyToHerdr = { [model, weak view] direction in
            // 本機捲動時 Page 鍵捲本機緩衝一頁;alternate screen 與舊主機才交給 herdr 的 page_key。
            if (model as? any LocalScrollReporting)?.scrollsPagesLocally == true, let view {
                let rows = view.getTerminal().rows
                if direction == .up { view.scrollUp(lines: rows) } else { view.scrollDown(lines: rows) }
            } else {
                model.scrollPage(direction, rows: view?.getTerminal().rows ?? 1)
            }
        }
        context.coordinator.install(on: view)
        // 長按「選取文字」(#896):本機 buffer 的列在長按當下取(整份歷史加畫面)。
        context.coordinator.onSelectText = { [weak view, handle] in
            guard let view else { return }
            handle.selectTextRequest = SelectTextRequest(localRows: view.getTerminal().softWrapRows())
        }
        // 選取拷貝併回自動折行時的主機依據(#1745)。
        if let source = model as? any TerminalTextSelecting {
            view.readHostText = { (try? await source.readHostText()) ?? nil }
        }
        handle.screen = screen
        // 畫面更新(含游標移動)後由 `rangeChanged` 通知，把輸入元件移到游標格子。
        view.notifyUpdateChanges = true
        let source = model as? any SourceTerminal
        // 來源的終端機:模擬器的滑鼠回報不送(見 `send`),捲動由這裡的手勢交給主機。
        if source?.isSourceTerminal == true { view.allowMouseReporting = false }
        // 模式回報給 model:alternate screen 的程式自己處理捲動,沒有「最新」可回(#922)。
        let reportModes: @MainActor (PurrdrTerminalView) -> Void = { view in
            let terminal = view.getTerminal()
            if let source = model as? any SourceTerminal {
                source.setTerminalModes(alternateScreen: terminal.isCurrentBufferAlternate, mouseReporting: terminal.mouseMode != .off)
            } else {
                (model as? any ProgramScrollReporting)?.setProgramHandlesScroll(terminal.isCurrentBufferAlternate)
            }
        }
        (model as? any TerminalReplayRendering)?.attachReplayRenderer { [weak view] replay in
            guard let view else { return }
            view.getTerminal().feedReplay(replay)
            reportModes(view)
        }
        (model as? any LocalScrollReporting)?.attachLocalScroller { [weak view] in
            guard let view else { return }
            let bottom = max(0, view.contentSize.height - view.bounds.height)
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: bottom), animated: true)
        }
        // 來源持有尺寸:格數在那批輸出之前套到畫面(要在 attach 之前登記)。
        // 照來源的欄列數排時,模擬器回報的是來源的格數:手機放得下幾格改由容器回報。
        screen.onDeviceGrid = { [model] grid in model.viewDidResize(columns: grid.columns, rows: grid.rows) }
        (model as? any SourceTerminal)?.attachSourceGrid { [weak screen] grid in screen?.sourceGrid = grid }
        model.attach { [weak view] bytes in
            guard let view else { return }
            view.feed(byteArray: ArraySlice(bytes))
            reportModes(view)
        }
        return screen
    }

    func updateUIView(_ screen: TerminalScreenContainer, context: Context) {
        let view = screen.terminalView
        if screen.obscuredBottom != obscuredBottom { screen.obscuredBottom = obscuredBottom }
        if screen.hiddenBottomRows != hiddenBottomRows { screen.hiddenBottomRows = hiddenBottomRows }
        // 本機捲動與遠端捲動隨連線與 alternate screen 切換(model 的 `usesRemoteScroll` 讀取會讓這裡跟著更新)。
        let scrollsLocally = !model.usesRemoteScroll
        if view.isScrollEnabled != scrollsLocally { view.isScrollEnabled = scrollsLocally }
        if view.appliedColorSchemeID != colors.id { Self.apply(colors, to: view) }
        _ = context.environment.dynamicTypeSize  // 系統字級變了要重畫(沒有偏好時字級跟隨系統)
        let font = Self.font(model.fontSize, bold: legibilityWeight == .bold)
        if view.font.pointSize != font.pointSize || view.font.fontName != font.fontName {
            view.font = font
            // 來源持有尺寸:字級變了格子大小跟著變,終端機視圖要重新排成同樣的欄列數。
            screen.setNeedsLayout()
            screen.layoutIfNeeded()
            screen.cursorMayHaveMoved()
        }
    }

    /// 套用配色(#1506):16 色、背景、前景;Pane 終端機與登入 Shell 共用這一個套用點。預設配色就是原本的黑底淺灰字。
    static func apply(_ scheme: TerminalColorScheme, to view: PurrdrTerminalView) {
        let palette = scheme.ansi.map { SwiftTerm.Color(red8: UInt16($0.red), green8: UInt16($0.green), blue8: UInt16($0.blue)) }
        view.installColors(palette)
        view.installedPalette = palette
        view.nativeBackgroundColor = UIColor(scheme.background)
        view.nativeForegroundColor = UIColor(scheme.foreground)
        view.caretColor = .systemGray // palette:exempt 終端機游標屬終端機配色(使用者可選),不在色票範圍
        view.appliedColorSchemeID = scheme.id
    }

    static func font(_ size: Double, bold: Bool = false) -> UIFont {
        TerminalTypography.font(size: size, bold: bold)
    }

    @MainActor
    final class Coordinator: NSObject, TerminalViewDelegate, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
        let model: any TerminalSessionModel
        private var stepper = TerminalScrollStepper(rowHeight: TerminalTypography.cellHeight(fontSize: 13))
        private var lastTranslationY = 0.0
        /// 手指最後一次移動的時刻(停住再放開不啟動慣性)。
        private var lastMoveTimestamp: CFTimeInterval = 0
        private var momentum: TerminalScrollMomentum?
        private weak var momentumView: PurrdrTerminalView?
        private var momentumLocation = CGPoint.zero
        /// 慣性開始時的輸入序號:之後有按鍵或貼上(回到最新)就停掉慣性,不再把畫面捲回去。
        private var momentumInputSerial = 0
        private var lastTickTimestamp: CFTimeInterval?
        private var displayLink: CADisplayLink?
        private var tapToStopRecognizer: UITapGestureRecognizer?
        private let pinchZoom: TerminalPinchZoom

        let clipboardRequests: ClipboardWriteRequests
        /// 長按選單的「選取文字」(#896);由 `makeUIView` 設定。
        var onSelectText: (() -> Void)?

        init(model: any TerminalSessionModel, clipboardRequests: ClipboardWriteRequests) {
            self.model = model
            self.clipboardRequests = clipboardRequests
            pinchZoom = TerminalPinchZoom(model: model)
        }

        func install(on view: PurrdrTerminalView) {
            if model is any TerminalTextSelecting {
                view.addInteraction(UIContextMenuInteraction(delegate: self))
            }
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            pinch.delegate = self
            view.addGestureRecognizer(pinch)
            // 登入 Shell 一直在本機捲,不裝遠端捲動的手勢;Pane 終端機裝上,是否生效看 `usesRemoteScroll`(gestureRecognizerShouldBegin)。
            guard model.hasRemoteScrollGesture else { return }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            view.addGestureRecognizer(pan)
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapToStop(_:)))
            tap.delegate = self
            tap.cancelsTouchesInView = true
            view.addGestureRecognizer(tap)
            tapToStopRecognizer = tap
            // 導覽列被捲動隱藏時,點一下恢復(#920);不吃掉點擊,照常交給輸入元件。
            let reveal = UITapGestureRecognizer(target: self, action: #selector(tapToReveal(_:)))
            reveal.delegate = self
            reveal.cancelsTouchesInView = false
            view.addGestureRecognizer(reveal)
            // 捏合(兩指)與滑動(一指)預設就不會同時辨識。不能用 `require(toFail: pinch)`:
            // 一指時捏合要等手指離開才失敗，滑動被壓到放開才開始，一列都沒送出(#94)。
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let select = UIAction(title: String(localized: "Select Text"), image: UIImage(systemName: "text.cursor")) { _ in
                    self?.onSelectText?()
                }
                select.accessibilityIdentifier = "terminal.selectText"
                return UIMenu(children: [select])
            }
        }

        /// 只接手垂直滑動;水平滑動留給系統(例如返回手勢)。
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            if gesture === tapToStopRecognizer { return momentum != nil }
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            // 主機認得重播時由模擬器本機捲動;只有 alternate screen 或舊主機才由這裡送滾輪。
            guard model.usesRemoteScroll else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.y) >= abs(velocity.x)
        }

        /// 手指位移經步距與加速換成列數,放開後依速度繼續慣性;自然捲動(手指往下 = 往上捲)。
        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view as? PurrdrTerminalView else { return }
            switch gesture.state {
            case .began:
                stopMomentum()
                stepper = TerminalScrollStepper(rowHeight: TerminalTypography.cellHeight(fontSize: model.fontSize))
                lastTranslationY = 0
                lastMoveTimestamp = CACurrentMediaTime()
            case .changed:
                let translationY = gesture.translation(in: view).y
                let distance = translationY - lastTranslationY
                lastTranslationY = translationY
                if distance != 0 { lastMoveTimestamp = CACurrentMediaTime() }
                scroll(in: view, distance: distance, speed: abs(gesture.velocity(in: view).y), at: gesture.location(in: view))
            case .ended:
                startMomentum(in: view, releaseVelocity: gesture.velocity(in: view).y, at: gesture.location(in: view))
            default:
                stopMomentum()
            }
        }

        @objc func tapToReveal(_ gesture: UITapGestureRecognizer) {
            (model as? any NavigationBarHiding)?.revealNavigationBar()
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gesture is UITapGestureRecognizer && gesture !== tapToStopRecognizer
        }

        /// 慣性中點一下只停止:不轉成點擊、不叫出鍵盤。
        @objc func tapToStop(_ gesture: UITapGestureRecognizer) {
            stopMomentum()
        }

        private func scroll(in view: PurrdrTerminalView, distance: Double, speed: Double, at location: CGPoint) {
            let rows = stepper.consume(distance: distance, speed: speed)
            guard rows != 0 else { return }
            let terminal = view.getTerminal()
            let cell = TerminalCellPosition(
                x: location.x, y: location.y - view.bounds.minY,
                cellWidth: view.bounds.width / CGFloat(max(terminal.cols, 1)),
                cellHeight: view.bounds.height / CGFloat(max(terminal.rows, 1)))
            model.scroll(rows > 0 ? .up : .down, rows: abs(rows), column: cell.column, row: cell.row)
        }

        private func startMomentum(in view: PurrdrTerminalView, releaseVelocity: Double, at location: CGPoint) {
            stopMomentum()
            let idle = (CACurrentMediaTime() - lastMoveTimestamp) * 1000
            guard let started = TerminalScrollMomentum(releaseVelocity: releaseVelocity, millisecondsSinceLastMove: idle) else { return }
            momentum = started
            momentumView = view
            momentumLocation = location
            lastTickTimestamp = nil
            momentumInputSerial = model.inputSerial
            let link = CADisplayLink(target: self, selector: #selector(momentumTick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        @objc private func momentumTick(_ link: CADisplayLink) {
            guard var current = momentum, let view = momentumView, model.inputSerial == momentumInputSerial else {
                stopMomentum()
                return
            }
            let previous = lastTickTimestamp ?? link.timestamp
            lastTickTimestamp = link.timestamp
            let distance = current.advance(elapsedMilliseconds: (link.timestamp - previous) * 1000)
            momentum = current
            scroll(in: view, distance: distance, speed: abs(current.velocity), at: momentumLocation)
            if !current.isActive {
                stopMomentum()
            }
        }

        private func stopMomentum() {
            displayLink?.invalidate()
            displayLink = nil
            momentum = nil
            momentumView = nil
        }

        /// 慣性進行中,點一下的辨識器要先於 SwiftTerm 自己的點擊手勢成立,吃掉這次點擊。
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gesture === tapToStopRecognizer && momentum != nil
        }

        /// 過程中只縮放畫面(不改字級、不重算欄列);放開才一次套用字級(SwiftTerm #272)。
        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            let terminal = gesture.view
            switch gesture.state {
            case .began:
                pinchZoom.begin()
                terminal?.clipsToBounds = true
            case .changed:
                let visualScale = CGFloat(pinchZoom.update(scale: Double(gesture.scale)))
                terminal?.layer.transform = CATransform3DMakeScale(visualScale, visualScale, 1)
            case .ended:
                terminal?.layer.transform = CATransform3DIdentity
                terminal?.clipsToBounds = false
                pinchZoom.end(scale: Double(gesture.scale))
            case .cancelled, .failed:
                terminal?.layer.transform = CATransform3DIdentity
                terminal?.clipsToBounds = false
                pinchZoom.cancel()
            default:
                break
            }
        }

        // MARK: TerminalViewDelegate

        /// 模擬器自己產生的位元組(回答程式的查詢、滑鼠回報);按鍵走輸入元件,不經這裡。
        nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
            let bytes = Data(data)
            MainActor.assumeIsolated {
                // 來源的終端機在電腦上已經有自己的畫面回答查詢,手機再回一次會變成多打的字。
                guard (model as? any SourceTerminal)?.isSourceTerminal != true else { return }
                model.type(bytes)
            }
        }

        nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            MainActor.assumeIsolated {
                guard (source as? PurrdrTerminalView)?.showsSourceGrid != true else { return }
                model.viewDidResize(columns: newCols, rows: newRows)
            }
        }

        /// 只開 http(s) 連結。
        nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            MainActor.assumeIsolated {
                guard let url = TerminalLinks.openableURL(link) else { return }
                UIApplication.shared.open(url)
            }
        }

        /// OSC 52 只能寫、不能讀。主機要寫剪貼簿先問使用者(#578),允許才寫、只寫這支手機。
        nonisolated func clipboardCopy(source: TerminalView, content: Data) {
            MainActor.assumeIsolated { clipboardRequests.receive(content) }
        }

        nonisolated func setTerminalTitle(source: TerminalView, title: String) {}
        nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        nonisolated func scrolled(source: TerminalView, position: Double) {
            MainActor.assumeIsolated {
                guard let reporter = model as? any LocalScrollReporting, !model.usesRemoteScroll else { return }
                let rows = LocalScrollOffset.rowsAwayFromBottom(
                    contentHeight: source.contentSize.height, viewportHeight: source.bounds.height,
                    offsetY: source.contentOffset.y, cellHeight: source.bounds.height / CGFloat(max(source.getTerminal().rows, 1)))
                reporter.setLocalScrollOffset(rows: rows)
                // 已捲到本機 scrollback 最頂(#1377):沒有更早的記錄了。
                (model as? any EarliestHistoryReporting)?.setReachedEarliestHistory(
                    LocalScrollOffset.isAtEarliest(
                        contentHeight: source.contentSize.height, viewportHeight: source.bounds.height,
                        offsetY: source.contentOffset.y, cellHeight: source.bounds.height / CGFloat(max(source.getTerminal().rows, 1))))
            }
        }
        nonisolated func bell(source: TerminalView) {}
        nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {
            MainActor.assumeIsolated { (source.superview as? TerminalScreenContainer)?.terminalDisplayDidUpdate() }
        }
    }
}

/// 終端機畫面與疊在游標格子上的輸入元件、組字浮層。
final class TerminalScreenContainer: UIView, UIScrollViewDelegate {
    let terminalView: PurrdrTerminalView
    let textInput = TerminalTextInputView(frame: .zero)
    let compositionOverlay = TerminalCompositionOverlay(frame: .zero)
    private var isCursorUpdateQueued = false

    /// 鍵盤升降不改終端機視圖的高度(也就不改列數),只上移到游標可見(#357)。
    var pinsAgainstKeyboard = false {
        didSet {
            guard pinsAgainstKeyboard != oldValue else { return }
            terminalView.autoresizingMask = pinsAgainstKeyboard ? [] : [.flexibleWidth, .flexibleHeight]
            clipsToBounds = pinsAgainstKeyboard
            setNeedsLayout()
        }
    }
    /// 蓋在底部的按鍵列高度(#921):只影響游標可見的區域,不改終端機高度與格數。
    var obscuredBottom: Double = 0 {
        didSet { if obscuredBottom != oldValue { setNeedsLayout() } }
    }
    /// 手機上略過的最底列數(#1378):那幾列整個移到容器底下裁掉,不改終端機視圖的高度與格數。
    var hiddenBottomRows = 0 {
        didSet { if hiddenBottomRows != oldValue { setNeedsLayout() } }
    }
    /// 來源持有尺寸時的欄列數(#1607);`nil` 是手機持有尺寸(終端機視圖跟著容器)。
    var sourceGrid: TerminalGrid? {
        didSet {
            guard sourceGrid != oldValue else { return }
            guard sourceGrid != nil else { return removePanner() }
            // 要在改視圖大小之前:模擬器回報的格數不再是手機的。
            terminalView.showsSourceGrid = true
            installPanner()
            setNeedsLayout()
            // 這批輸出接著就要餵進去,格數要先到位。
            layoutSourceGrid()
        }
    }
    /// 照來源的欄列數排時,手機放得下幾格(轉向、鍵盤以外的版面變化、字級改了才會不同)。
    var onDeviceGrid: ((TerminalGrid) -> Void)?
    private var deviceGrid: TerminalGrid?
    private var isDeviceGridReportQueued = false
    /// 來源持有尺寸時包住終端機視圖的捲動容器:畫面比手機大時可上下左右移動。
    private(set) var panner: UIScrollView?
    /// 上次為它捲動過的游標位置;沒變就不動,使用者自己移開的畫面不被拉回去。
    private var cursorFollow = TerminalCursorFollow()
    private var viewport = TerminalKeyboardViewport()
    private var keyboardVisible = false
    private var keyboardObservers: [any NSObjectProtocol] = []

    init(terminalView: PurrdrTerminalView) {
        self.terminalView = terminalView
        super.init(frame: .zero)
        terminalView.frame = bounds
        terminalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(terminalView)
        addSubview(compositionOverlay)
        addSubview(textInput)
        textInput.editActionTarget = terminalView
        textInput.onCompositionChange = { [weak self] in self?.updateCompositionOverlay() }
        terminalView.textInput = textInput
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutSourceGrid()
        layoutTerminalAgainstKeyboard()
        placeTextInput()
    }

    private func installPanner() {
        guard panner == nil else { return }
        let panner = UIScrollView(frame: bounds)
        panner.delegate = self
        panner.contentInsetAdjustmentBehavior = .never
        panner.accessibilityIdentifier = "terminal.panner"
        insertSubview(panner, at: 0)
        terminalView.autoresizingMask = []
        // 本機歷史捲到頭時,讓外層接著捲。
        terminalView.bounces = false
        panner.addSubview(terminalView)
        self.panner = panner
    }

    /// 換回手機持有尺寸:拿掉捲動容器,終端機視圖重新跟著容器(那批輸出接著就要餵進去,格數要先到位)。
    private func removePanner() {
        guard let panner else { return }
        terminalView.showsSourceGrid = false
        deviceGrid = nil
        insertSubview(terminalView, at: 0)
        panner.removeFromSuperview()
        self.panner = nil
        cursorFollow = TerminalCursorFollow()
        terminalView.bounces = true
        terminalView.autoresizingMask = pinsAgainstKeyboard ? [] : [.flexibleWidth, .flexibleHeight]
        if pinsAgainstKeyboard {
            layoutTerminalAgainstKeyboard()
        } else {
            terminalView.frame = bounds
        }
        terminalView.layoutIfNeeded()
        setNeedsLayout()
    }

    /// 終端機視圖排成來源的欄列數(SwiftTerm 由視圖大小算格數),超出容器的部分由外層捲動;游標保持看得到。
    private func layoutSourceGrid() {
        guard let sourceGrid, let panner, bounds.width > 0, bounds.height > 0 else { return }
        panner.frame = bounds
        // 畫面比手機小的地方接著終端機底色。
        panner.backgroundColor = terminalView.nativeBackgroundColor
        panner.contentInset.bottom = obscuredBottom
        panner.verticalScrollIndicatorInsets.bottom = obscuredBottom
        let terminal = terminalView.getTerminal()
        let current = terminalView.getOptimalFrameSize()
        let cell = CGSize(width: current.width / CGFloat(max(terminal.cols, 1)), height: current.height / CGFloat(max(terminal.rows, 1)))
        // 多半點:浮點誤差不能讓 SwiftTerm 少算一欄一列。
        let size = CGSize(width: cell.width * CGFloat(sourceGrid.columns) + 0.5, height: cell.height * CGFloat(sourceGrid.rows) + 0.5)
        if terminalView.frame.size != size { terminalView.frame = CGRect(origin: .zero, size: size) }
        terminalView.layoutIfNeeded()
        if panner.contentSize != size { panner.contentSize = size }
        revealCursor(cell: cell)
        reportDeviceGrid(cell: cell)
    }

    private func reportDeviceGrid(cell: CGSize) {
        let height = pinsAgainstKeyboard
            ? viewport.terminalHeight(container: .init(width: bounds.width, height: bounds.height), keyboardVisible: keyboardVisible)
            : bounds.height
        let grid = TerminalGrid.fitting(width: bounds.width, height: height, cellWidth: cell.width, cellHeight: cell.height)
        guard grid != deviceGrid else { return }
        deviceGrid = grid
        scheduleDeviceGridReport()
    }

    /// 這裡在排版(或 SwiftUI 更新)中途,改 model 要等它結束;同一輪的多次變化併成最後一次。
    private func scheduleDeviceGridReport() {
        guard !isDeviceGridReportQueued else { return }
        isDeviceGridReportQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isDeviceGridReportQueued = false
            // 期間換回手機持有尺寸就不用回報:模擬器會自己回報。
            if let grid = self.deviceGrid { self.onDeviceGrid?(grid) }
        }
    }

    private func revealCursor(cell: CGSize) {
        guard let panner, !panner.isDragging, !panner.isDecelerating else { return }
        let cursor = terminalView.getTerminal().getCursorLocation()
        // 可視範圍變了(鍵盤升降、旋轉)也要重新讓游標露出。
        let target = TerminalCursorFollow.Target(
            column: cursor.x, row: cursor.y, width: panner.bounds.width, height: panner.bounds.height - obscuredBottom)
        guard cursorFollow.shouldReveal(target) else { return }
        let rect = CGRect(x: CGFloat(cursor.x) * cell.width, y: CGFloat(cursor.y) * cell.height, width: cell.width, height: cell.height)
        panner.scrollRectToVisible(rect, animated: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        placeTextInput()
    }

    /// 使用者自己平移:暫停跟著游標,直到下一次打字或貼上。
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        cursorFollow.userPanned()
    }

    func userTyped() {
        cursorFollow.userTyped()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        keyboardObservers.forEach(NotificationCenter.default.removeObserver)
        keyboardObservers = []
        guard window != nil else { return }
        let center = NotificationCenter.default
        keyboardObservers = [
            center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardVisible = true }
            },
            center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardVisible = false }
            },
        ]
    }

    /// 終端機視圖的高度維持在鍵盤升起前;游標被鍵盤擋住就整個視圖上移(容器裁切)。
    private func layoutTerminalAgainstKeyboard() {
        guard sourceGrid == nil, pinsAgainstKeyboard, bounds.width > 0, bounds.height > 0 else { return }
        let height = viewport.terminalHeight(
            container: .init(width: bounds.width, height: bounds.height), keyboardVisible: keyboardVisible)
        // 上移量取整到列高(#471):列高 = 終端機視圖高度 / 列數,頂列不被切半
        let rows = terminalView.getTerminal().rows
        let rowHeight = rows > 0 ? Double(height) / Double(rows) : nil
        // 隱藏高度 = model 給的列數 × 列高(列數的 clamp 與一致性判斷都在 `TerminalBottomHiding`,畫面不自己算)。
        let hiddenBottom = rowHeight.map { $0 * Double(hiddenBottomRows) } ?? 0
        // 游標底緣用畫面上的列(游標所在列 + 1)× 列高,不用 `caretFrame`:後者在 iOS 是含 scrollback 的內容座標,
        // 往上捲或有歷史時會偏離畫面,位移就隨捲動位置變(畫面跳動)。
        let caretRow = terminalView.getTerminal().getCursorLocation().y
        let caretBottom = rowHeight.map { Double(caretRow + 1) * $0 } ?? Double(terminalView.caretFrame.maxY)
        let offset = TerminalKeyboardViewport.offset(
            caretBottom: caretBottom,
            visibleHeight: TerminalKeyboardViewport.visibleHeight(
                containerHeight: bounds.height, obscuredBottom: obscuredBottom),
            terminalHeight: height,
            rowHeight: rowHeight,
            hiddenBottom: hiddenBottom)
        let frame = CGRect(x: 0, y: offset, width: bounds.width, height: height)
        if terminalView.frame != frame { terminalView.frame = frame }
    }

    /// SwiftTerm 更新畫面(游標已移到新位置)後呼叫。
    func terminalDisplayDidUpdate() {
        layoutSourceGrid()
        layoutTerminalAgainstKeyboard()
        placeTextInput()
    }

    /// 字級改變後，等 SwiftTerm 重新排版再把輸入元件移到游標格子。
    func cursorMayHaveMoved() {
        guard !isCursorUpdateQueued else { return }
        isCursorUpdateQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.isCursorUpdateQueued = false
            self?.placeTextInput()
        }
    }

    private func placeTextInput() {
        let caret = terminalView.caretFrame
        guard caret.width > 0, caret.height > 0 else { return }
        // 游標在寬字元上時 caret 是兩格寬;輸入元件只佔一格。
        let cellWidth = caret.width / CGFloat(terminalView.cursorCellColumns)
        var cell = terminalView.convert(caret, to: self)
        cell.size.width = cellWidth
        textInput.frame = cell
        textInput.cellWidth = cellWidth
        // 組字浮層排在看得到的寬度內(來源的畫面可能比手機寬)。
        textInput.screenWidth = sourceGrid == nil ? terminalView.frame.maxX : bounds.width
        updateCompositionOverlay()
    }

    private func updateCompositionOverlay() {
        let box = textInput.compositionLayout.overlay
        let colors = terminalView.cursorCellColors
        compositionOverlay.show(
            textInput.composition.markedText,
            selectedRange: textInput.markedSelection,
            frame: CGRect(x: box.x, y: box.y, width: box.width, height: box.height),
            font: terminalView.font,
            cellWidth: textInput.cellWidth,
            textColor: colors.foreground,
            backgroundColor: colors.background
        )
    }
}

/// SwiftTerm 的終端機視圖，加上給 VoiceOver(與 UI 測試)讀的畫面文字。
/// 鍵盤焦點在 `TerminalTextInputView`;它自己不當 first responder,但點畫面、游標樣式照「聚焦」處理。
final class PurrdrTerminalView: TerminalView {
    weak var textInput: TerminalTextInputView?
    /// 視圖排成來源的欄列數中:這時回報的格數不是手機的。
    var showsSourceGrid = false
    /// 目前套用的 16 色(組字浮層取游標格子的顏色用)。
    var installedPalette = SwiftTerm.Color.defaultInstalledColors
    /// 目前套用的配色識別(#1506;換了才重套)。
    var appliedColorSchemeID: String?

    /// 不送滑鼠回報時(來源的終端機)也不裝模擬器的滑鼠拖曳手勢,免得它搶走捲動。
    override func mouseModeChanged(source: Terminal) {
        guard allowMouseReporting else { return }
        super.mouseModeChanged(source: source)
    }

    /// 程式是否開了 bracketed paste 模式(登入 Shell 用;Pane 終端機看不到 Pane 的模式)。
    var bracketedPasteMode: Bool { getTerminal().bracketedPasteMode }

    /// 模擬器看到的遠端程式模式(登入 Shell 直接接 PTY 才準)。
    var visibleProgramModes: TerminalProgramModes {
        let terminal = getTerminal()
        return .visible(applicationCursor: terminal.applicationCursor, alternateScreen: terminal.isCurrentBufferAlternate)
    }

    /// 游標所在字元佔的格數(寬字元 2)。
    var cursorCellColumns: Int {
        let terminal = getTerminal()
        let cursor = terminal.getCursorLocation()
        return max(1, Int(terminal.getCharData(col: cursor.x, row: cursor.y)?.width ?? 1))
    }

    /// 游標格子的文字色與背景色(反白時對調)。
    var cursorCellColors: (foreground: UIColor, background: UIColor) {
        let terminal = getTerminal()
        let cursor = terminal.getCursorLocation()
        guard let attribute = terminal.getCharData(col: cursor.x, row: cursor.y)?.attribute else {
            return (nativeForegroundColor, nativeBackgroundColor)
        }
        let foreground = color(attribute.fg, isForeground: true)
        let background = color(attribute.bg, isForeground: false)
        return attribute.style.contains(.inverse) ? (background, foreground) : (foreground, background)
    }

    private func color(_ color: SwiftTerm.Attribute.Color, isForeground: Bool) -> UIColor {
        switch color {
        case .defaultColor:
            return isForeground ? nativeForegroundColor : nativeBackgroundColor
        case .defaultInvertedColor:
            return isForeground ? nativeBackgroundColor : nativeForegroundColor
        case .trueColor(let red, let green, let blue):
            return UIColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1) // palette:exempt 終端機程式輸出的顏色(true color、256 色),不在色票範圍
        case .ansi256(let code):
            if Int(code) < installedPalette.count {
                let entry = installedPalette[Int(code)]
                return UIColor(red: CGFloat(entry.red) / 65535, green: CGFloat(entry.green) / 65535, blue: CGFloat(entry.blue) / 65535, alpha: 1) // palette:exempt 終端機程式輸出的顏色(true color、256 色),不在色票範圍
            }
            guard let rgb = XtermPalette.color(code) else { return nativeForegroundColor }
            return UIColor(red: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 1) // palette:exempt 終端機程式輸出的顏色(true color、256 色),不在色票範圍
        }
    }

    /// 主機的不折行文字(拷貝時併回自動折行的依據,見 `TerminalSoftWrap`)。
    var readHostText: (@MainActor () async -> String?)?
    /// 拷貝寫到哪裡(測試注入自己的)。只寫入與看 `changeCount`,不讀內容:讀別處寫的內容系統會跳詢問。
    var pasteboard = UIPasteboard.general
    /// 拷貝後等主機依據、改寫剪貼簿的工作(測試等它做完)。
    private(set) var copyRewrite: Task<Void, Never>?
    /// 目前這個選取向主機讀的依據;選取改變或取消就丟掉,所以一定是選取之後讀的(#1745)。
    private(set) var hostRead: SelectionHostRead?

    /// 一次選取的主機讀取。
    final class SelectionHostRead {
        let start: Position
        let end: Position
        /// 回來了的主機文字。
        fileprivate(set) var text: String?
        fileprivate(set) var task: Task<Void, Never>?

        init(start: Position, end: Position) {
            self.start = start
            self.end = end
        }
    }

    private var orderedSelection: (start: Position, end: Position)? {
        guard selection.active else { return nil }
        return Position.compare(selection.start, selection.end) == .before
            ? (selection.start, selection.end) : (selection.end, selection.start)
    }

    /// 選取跨兩列以上就先問主機,按「拷貝」時通常已經有結果,立刻貼上就是併好的。
    /// 拖曳選取途中範圍一直變,放開(`selectionPanChanged`)才問。
    private func refreshHostRead() {
        guard let range = orderedSelection, range.start.row != range.end.row else { return discardHostRead() }
        if let hostRead, hostRead.start == range.start, hostRead.end == range.end { return }
        discardHostRead()
        let isDragging = gestureRecognizers?.contains {
            $0 is UIPanGestureRecognizer && $0 !== panGestureRecognizer && ($0.state == .began || $0.state == .changed)
        } ?? false
        guard !isDragging else { return }
        hostRead = startHostRead(start: range.start, end: range.end)
    }

    private func startHostRead(start: Position, end: Position) -> SelectionHostRead? {
        guard let readHostText else { return nil }
        let read = SelectionHostRead(start: start, end: end)
        read.task = Task { [weak read] in
            let text = await readHostText()
            guard !Task.isCancelled else { return }
            read?.text = text
        }
        return read
    }

    private func discardHostRead() {
        hostRead?.task?.cancel()
        hostRead = nil
    }

    override func selectionChanged(source: Terminal) {
        super.selectionChanged(source: source)
        refreshHostRead()
    }

    /// SwiftTerm 的拖曳選取是加在這個視圖上的 pan 手勢:跟著它知道何時放開。
    override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        if gestureRecognizer is UIPanGestureRecognizer {
            gestureRecognizer.addTarget(self, action: #selector(selectionPanChanged(_:)))
        }
    }

    @objc func selectionPanChanged(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .ended { refreshHostRead() }
    }

    /// 拷貝選取(#1745):SwiftTerm 對沒有 `isWrapped` 的列一律補換行,所以不呼叫 `super.copy`(它直接寫系統剪貼簿)。
    /// 主機的依據已經回來就一次寫好;還沒回先照模擬器知道的寫,回來且剪貼簿沒被別人改過才換成併回後的。
    /// 主機沒回(讀取有連線層的請求期限)就留著已寫入的。
    override func copy(_ sender: Any?) {
        guard let range = orderedSelection else { return }
        let rows = getTerminal().softWrapRows(from: range.start, to: range.end)
        // 先拿走這次的讀取,取消選取才不會把它丟掉。
        var read = hostRead
        hostRead = nil
        // 取消選取時 SwiftTerm 一併拿掉選取用的拖曳手勢。
        selection.selectNone()
        copyRewrite?.cancel()
        copyRewrite = nil
        let pasteboard = self.pasteboard
        let text = TerminalSoftWrap.text(rows, hostText: read?.text)
        pasteboard.string = text
        let written = pasteboard.changeCount
        guard rows.count > 1, read?.text == nil else { return }
        read = read ?? startHostRead(start: range.start, end: range.end)
        guard let read else { return }
        copyRewrite = Task {
            await read.task?.value
            guard let hostText = read.text, !Task.isCancelled, pasteboard.changeCount == written else { return }
            let joined = TerminalSoftWrap.text(rows, hostText: hostText)
            if joined != text { pasteboard.string = joined }
        }
    }

    override var canBecomeFirstResponder: Bool { false }

    /// SwiftTerm 點畫面時要焦點：交給輸入元件。
    override func becomeFirstResponder() -> Bool {
        textInput?.becomeFirstResponder() ?? false
    }

    /// SwiftTerm 依這個決定點畫面的行為(連結、滑鼠回報)與游標樣式。
    override var isFirstResponder: Bool {
        textInput?.isFirstResponder ?? false
    }

    /// 目前畫面上的文字(去掉行尾空白)。
    override var accessibilityValue: String? {
        get {
            let terminal = getTerminal()
            return (0..<terminal.rows).map { row in
                (terminal.getLine(row: row)?.translateToString(
                    skipNullCellsFollowingWide: true, characterProvider: terminal.getCharacter(for:)
                ) ?? "").replacingOccurrences(of: " +$", with: "", options: .regularExpression)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
        }
        set {}
    }
}

extension UIColor {
    convenience init(_ color: ThemeColor) {
        self.init(red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255, alpha: 1)
    }
}
#endif
