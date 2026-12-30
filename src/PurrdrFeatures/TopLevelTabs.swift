import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

// 頂層 tab 的共用零件(#390、DESIGN.md「iPhone 頂層導覽」)。

/// 第二層的對話、Pane 終端機與登入 Shell 隱藏 tab bar(它們的底部已被輸入列與終端機按鍵列佔用)。
/// 只在窄視窗(iPhone、iPad 窄視窗與分割視窗);iPad 寬視窗是分欄,tab bar 留著。
///
/// 由持有導覽路徑的 tab 在堆疊根決定(`tabBarHidden(for:)`),不掛在被推入的頁面上:掛在頁面上時,
/// 返回動畫期間頁面還在、隱藏要等它被移除才失效,tab bar 晚約一個轉場才出現;
/// 路徑在返回一開始就變了,tab bar 跟著轉場出現(研究與量測見 docs/research/tabbar-hide-on-push.md)。
protocol HidesTabBarOnPush {
    /// 推入這一頁時要隱藏 tab bar。
    var hidesTabBar: Bool { get }
}

extension Sequence where Element: HidesTabBarOnPush {
    /// 路徑上任何一頁要隱藏就隱藏(例:版面圖之上再推入聊天)。
    var hidesTabBar: Bool { contains { $0.hidesTabBar } }
}

private struct TabBarHiddenWhenCompact: ViewModifier {
    let hidden: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        #if os(iOS)
        content.toolbarVisibility(hidden && sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
        #else
        content
        #endif
    }
}

extension View {
    /// 掛在 tab 的 `NavigationStack` 上:依導覽路徑在窄視窗隱藏 tab bar。
    func tabBarHidden<Path: Sequence>(for path: Path) -> some View where Path.Element: HidesTabBarOnPush {
        modifier(TabBarHiddenWhenCompact(hidden: path.hidesTabBar))
    }
}

/// 沒有可看的主機或內容時的空與不支援狀態(`ContentUnavailableView`,不停用、不隱藏 tab)。
struct TabUnavailableView: View {
    let title: LocalizedStringKey
    let systemImage: String
    let message: LocalizedStringKey
    let identifier: String

    var body: some View {
        ContentUnavailableView(title, systemImage: systemImage, description: Text(message))
            .emptyStateLabels()
            .accessibilityIdentifier(identifier)
            .scrollableEmptyState()
    }
}

/// 檔案 tab:選取中主機的檔案瀏覽。共用頂列(#500):電腦圖示選看哪台主機(只改選取中主機,不列所有主機)、「＋」上傳。
struct FilesTab: View {
    let hosts: HostsModel
    let addHost: () -> Void
    /// 檔案 tab 目前是不是被選中的 tab(TabView 會讓去過的 tab 留在階層,同意畫面與自動彈出只在選中時作用)。
    let isSelected: Bool
    /// 聊天檔案卡片的「在檔案中顯示」(#1142):套用後清掉。
    @Binding var reveal: FilesRevealRequest?

    /// 資料夾的導覽路徑(#620):第一層是家目錄,每往下一層資料夾推一個 `FolderRoute`。
    @State private var folderPath: [FolderRoute] = []
    @State private var unavailableQuery = ""
    @FocusState private var unavailableSearchFocused: Bool

    private var actions: TabTopBarActions {
        TabTopBarActions(addHost: addHost)
    }

    var body: some View {
        NavigationStack(path: $folderPath) {
            if hosts.hasNoHostToShow {
                TabUnavailableView(
                    title: "No Hosts", systemImage: "folder",
                    message: "Add a host to browse its files.", identifier: "files.noHost")
                    .topBarPage(unavailableContent(picker: nil))
            } else {
                let gate = hosts.selectedFileManagementGate
                // 資料夾頁登記在閘門外層:檢查中或離線時,已經推入的資料夾仍有頁面可畫(否則系統顯示黃色警告符號)。
                FolderPages(model: hosts.member(for: hosts.selection).folderBrowser(), path: $folderPath) { browser in
                    FileManagementGateView(
                        gate: gate,
                        switchModel: hosts.selectedFileManagementSwitch, isSelected: isSelected,
                        unavailableContent: { unavailableContent(picker: hosts.screens.selectedHostPicker()) },
                        available: {
                            FolderBrowserView(
                                model: browser, level: .root(hostPicker: hosts.screens.selectedHostPicker(), actions: actions),
                                path: $folderPath, rootPath: browser.path)
                        })
                }
                // 換主機,或同一台主機的連線重建(閘門是新的)就換一個 model。
                .id(FilesStackID(host: hosts.selection, gate: ObjectIdentifier(gate)))
                // 不能再看檔案了(關掉開關、主機服務太舊):退回說明那一頁。
                .onChange(of: gate.state) { _, state in
                    switch state {
                    case .switchedOff, .needsNewerHostService: folderPath = []
                    case .available, .checking, .offline: break
                    }
                }
            }
        }
        .onChange(of: hosts.selection) { folderPath = [] }
        .onChange(of: hosts.hasNoHostToShow) { folderPath = [] }
        .task(id: reveal) { applyReveal() }
    }

    /// 把「在檔案中顯示」的資料夾路徑鏈整條換成導覽路徑(ADR-0029:路徑 = 返回鏈);主機不是選取中的就不動。
    private func applyReveal() {
        guard let request = reveal else { return }
        reveal = nil
        guard request.host == hosts.selection else { return }
        folderPath = request.routes.map { FolderRoute(path: $0) }
    }

    /// 還不能瀏覽檔案時的頂列:同一個版型,上傳停用。
    private func unavailableContent(picker: HostPickerModel?) -> TopBarContent {
        TopBarContent(
            tab: .files, title: "Files",
            hostScope: .selected(hostName: picker?.selectedOption?.name),
            hostMenu: picker.map { AnyView(HostSelectionMenu(model: $0, addHost: addHost)) },
            hostIdentifier: "files.host",
            plus: AnyView(TopBarPlusButton(title: "Upload File", identifier: "files.upload") {}.disabled(true)),
            search: TopBarContent.Search(text: $unavailableQuery, focus: $unavailableSearchFocused, identifier: "files.search"))
    }
}

private struct FilesStackID: Hashable {
    let host: HostSelection
    let gate: ObjectIdentifier
}

/// 流量 tab:原「數據用量」頁(#354)的新位置。大標題「流量」,右側只有電腦圖示圓鈕(篩選主機)。
struct TrafficTab: View {
    let hosts: HostsModel

    var body: some View {
        NavigationStack {
            DataUsageScreen(make: { hosts.screens.dataUsage() })
        }
    }
}

/// 檔案 tab 的閘門畫面(#1134):依 `FileManagementGate.state` 顯示檔案、檢查中、需要更新主機服務、開關沒開或無法連線。
/// 進來與回到前景都重新判斷;文字白話、只給可拷貝的指令。
private struct FileManagementGateView<Available: View>: View {
    let gate: FileManagementGate
    /// 同一台主機的開關與同意(設定頁共用,#1251)。
    let switchModel: FileManagementSwitchModel
    let isSelected: Bool
    let unavailableContent: () -> TopBarContent
    let available: () -> Available
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch gate.state {
            case .available:
                available()
            case .checking:
                PageSkeleton(identifier: "files.checking")
                    .topBarPage(unavailableContent())
            case .needsNewerHostService(let installed):
                ContentUnavailableView {
                    Label("Update the Host Service to Manage Files", systemImage: "folder")
                } description: {
                    HostServiceCommandRows(
                        message: HostServiceUpdateHint.manageFilesCommand,
                        commands: HostServiceUpdates.commands(installed: installed ?? "0.0.0"), identifier: "files.update")
                }
                .emptyStateLabels()
                .accessibilityIdentifier("files.unsupported")
                .scrollableEmptyState()
                .pullToReload { await gate.refresh() }
                .topBarPage(unavailableContent())
            case .switchedOff:
                ContentUnavailableView {
                    Label("File Management Isn’t On Yet", systemImage: "folder")
                        .accessibilityIdentifier("files.switchedOff")
                } description: {
                    Text("Turn it on to see the files on this host.")
                } actions: {
                    Button("Turn On File Management") { switchModel.setOn(true) }
                        .primaryInlineButton()
                        .accessibilityIdentifier("files.switchedOff.enable")
                }
                .emptyStateLabels()
                .scrollableEmptyState()
                .topBarPage(unavailableContent())
            case .offline:
                TabUnavailableView(
                    title: "Can’t Reach This Host", systemImage: "wifi.slash",
                    message: "Check that the host is on, then try again.", identifier: "files.offline")
                    .pullToReload { await gate.refresh() }
                    .topBarPage(unavailableContent())
            }
        }
        .sheet(
            isPresented: Binding(
                get: { switchModel.presentsConsentInFilesGate(filesTabIsSelected: isSelected) },
                set: { if !$0 && isSelected { switchModel.cancelConsent() } })
        ) {
            FileManagementConsentSheet(model: switchModel)
                .interruptionTask()
        }
        // 進入「開關沒開」時,第一次(沒同意、沒「之後再說」)自動問一次;規則在 model(#1251)。
        // 只在檔案 tab 選中時問;變成選中時補判斷一次,離開時收掉自己彈的同意並重置(不留給設定頁的開關)。
        .onChange(of: gate.state, initial: true) { _, state in
            if state == .switchedOff { switchModel.autoRequestConsentIfNeeded(filesTabIsSelected: isSelected) }
        }
        .onChange(of: isSelected) { _, selected in
            if selected {
                if gate.state == .switchedOff { switchModel.autoRequestConsentIfNeeded(filesTabIsSelected: true) }
            } else {
                if switchModel.isAskingConsent { switchModel.cancelConsent() }
                switchModel.resetAutoPrompt()
            }
        }
        .task { await gate.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await gate.refresh() } }
        }
    }
}
