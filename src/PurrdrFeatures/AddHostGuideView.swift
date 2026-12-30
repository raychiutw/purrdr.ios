import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 引導交給外層做的事。引導的每一頁共用**同一個參照**,由 `AddHostGuideScreen` 建一次後不再換(#1616)。
///
/// 閉包不能直接當頁面的屬性:SwiftUI 比閉包看的是它抓住的內容,抓到的東西每次不同或比不出相等,
/// 外層每重建一次引導,頁面就被當成改了而重新求值。
/// 推論(沒有單獨隔離驗證):頁面的 body 裡宣告下一頁的 `navigationDestination`,重新求值又重登記目的地、
/// 讓外層再重建,偶爾會重算上千次(曾 7 秒一萬多次;同時間完成頁的通知開關點了沒反應,兩者只有相關性)。
@MainActor
final class AddHostGuideActions {
    let onSaved: (HostConfiguration) -> Void
    /// 存好主機的當下(還在最後一頁):讓 app 先登記這台主機,最後一頁才拿得到它的通知開關。
    let onAdded: (HostConfiguration) -> Void
    /// 這台主機的推播開關(最後一頁用)。
    let hostPush: (UUID) -> HostPush?
    /// 最後一頁的開關還沒配對時點「Pair This Host First」:開這台主機的配對引導。
    let onPair: (UUID) -> Void

    init(
        onSaved: @escaping (HostConfiguration) -> Void, onAdded: @escaping (HostConfiguration) -> Void,
        hostPush: @escaping (UUID) -> HostPush?, onPair: @escaping (UUID) -> Void
    ) {
        self.onSaved = onSaved
        self.onAdded = onAdded
        self.hostPush = hostPush
        self.onPair = onPair
    }
}

/// 持有引導 model 的畫面:push 進來時建一次，父畫面重新計算 body 也不會換掉進行中的引導。
struct AddHostGuideScreen: View {
    @State private var model: AddHostGuideModel
    /// 只用第一次建立的那一份:傳進來的閉包只能抓參照與這個引導不會變的值。
    @State private var actions: AddHostGuideActions
    /// 登記目前的引導,外部連結進來時判斷有沒有進度(F10、#1163)。
    var onModel: (AddHostGuideModel) -> Void = { _ in }
    /// 第一個畫面是引導的第幾頁。app 一律是 0;測試直接停在完成頁,量它的重新求值。
    var firstPage = 0

    init(
        make: () -> AddHostGuideModel, onSaved: @escaping (HostConfiguration) -> Void,
        onAdded: @escaping (HostConfiguration) -> Void = { _ in }, hostPush: @escaping (UUID) -> HostPush? = { _ in nil },
        onPair: @escaping (UUID) -> Void = { _ in }
    ) {
        _model = State(initialValue: make())
        _actions = State(initialValue: AddHostGuideActions(onSaved: onSaved, onAdded: onAdded, hostPush: hostPush, onPair: onPair))
    }

    /// 引導出現時登記給設定流程(外部連結進來時判斷有沒有進度)。
    func registered(in flow: SettingsFlow) -> Self {
        var copy = self
        copy.onModel = { [weak flow] in flow?.activeGuide = $0 }
        return copy
    }

    var body: some View {
        AddHostGuidePage(model: model, page: firstPage, actions: actions)
            .onAppear { onModel(model) }
            // 第一頁離開畫面(系統返回鈕或左緣滑回)就是取消整個引導;疊上第二頁時第一頁只是被蓋住,不取消。
            .onDisappear { if model.pages.count == 1 { model.cancel() } }
    }
}

/// 引導的一頁:外層與 `AddHostGuideView` 之間的隔層,外層重建引導時頁面不跟著重新求值(#1616)。
///
/// 只能放**參照與 `Int`**(`AddHostGuidePageGuardTests` 守門)。實測:直接推 `AddHostGuideView` 時,頭約半秒的重建都會讓頁面重新求值,
/// 那段時間兩次重建之間只有它的 `@State` 位元組不同,`Equatable` 也沒用;加上這一層後連續重建 100 次都不重算。
/// 推論(SwiftUI 未公開):比對新舊值的欄位比對表是第一次比較後才在背景建好,建好前整塊比位元組,`@State` 的填充位元組是殘值就被當成改了。
/// 這一層沒有填充位元組,傳入的東西沒換就逐位元相同。
struct AddHostGuidePage: View {
    let model: AddHostGuideModel
    let page: Int
    let actions: AddHostGuideActions

    var body: some View {
        AddHostGuideView(model: model, page: page, actions: actions)
    }
}

/// 新增主機引導(#341,版面「2 底部玻璃面板」,DESIGN.md「新增主機引導」):
/// 上方大圖示與問題，選項(玻璃膠囊)與主要按鈕在底部浮動的玻璃面板;步驟、指令、欄位是內容層，不用玻璃。
/// 一頁只問一件事;每一步是 push 進來的一頁,左上是系統返回鈕(第一頁離開引導、之後回上一步),沒有另外的 Cancel;每個指令可拷貝與分享到電腦。
struct AddHostGuideView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var model: AddHostGuideModel
    /// 這一頁是第幾頁(0 是第一頁):每一步是一頁 push,下一頁由這一頁推出,系統返回鈕對應 `model.back()`(#622)。
    var page = 0
    /// 只放參照,不要把閉包直接放進這個畫面的屬性(見 `AddHostGuideActions`)。
    let actions: AddHostGuideActions
    @Environment(\.openURL) private var openURL
    @State private var expandedHelp: AddHostGuideModel.Field?
    @State private var showOtherWays = false
    @State private var scanning = false
    @State private var manualExpanded = false
    @State private var showRelaySetup = false
    @Environment(\.pairingCodeScanSource) private var scanSource
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focus: AddHostGuideModel.Field?

    var body: some View {
        if step == .hostService, let install = model.hostServiceInstall {
            hostServicePage(install)
        } else {
            guidePage
        }
    }

    /// 主機服務那一頁(#778):檢查、同意、代裝;裝好或本來就有才繼續到完成頁。
    private func hostServicePage(_ install: HostServiceInstallModel) -> some View {
        HostServiceInstallView(model: install, system: model.system) { model.completeHostService() }
            #if os(iOS)
            .navigationBarBackButtonHidden(true)
            #endif
            .navigationDestination(isPresented: nextPagePresented) {
                AddHostGuidePage(model: model, page: page + 1, actions: actions)
            }
    }

    private var guidePage: some View {
        ScrollViewReader { scroller in
            scrollContent
                // 展開「Enter It Manually」後欄位會落在底部面板底下點不到:捲到配對頁最下面(面板上緣)。
                .onChange(of: manualExpanded) { _, expanded in
                    guard expanded else { return }
                    // 展開動畫與版面更新完才捲得到新的底部。
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation { scroller.scrollTo(Self.pairBottomID, anchor: .bottom) }
                    }
                }
                // 焦點改變時鍵盤升降、底部面板收放(#812),版面跟著變:聚焦的欄位不能落在鍵盤上方的列底下,
                // 收起鍵盤後面板回來也不能蓋住剛才的欄位(#832)。等鍵盤動畫與版面更新完再捲。
                .onChange(of: focus) { previous, focused in
                    guard let target = AddHostGuideModel.scrollTarget(
                        after: previous, focus: focused, step: step, manualPairingExpanded: manualExpanded) else { return }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation {
                            switch target {
                            case .field(let field): scroller.scrollTo(field, anchor: focused == nil ? .bottom : .center)
                            case .pairBottom: scroller.scrollTo(Self.pairBottomID, anchor: .bottom)
                            }
                        }
                    }
                }
        }
    }

    private static let pairBottomID = "guide.pairBottom"

    private var scrollContent: some View {
        ScrollView {
            VStack(spacing: 24) {
                if !showsOnlyVerificationCode {
                    hero
                    VStack(spacing: 8) {
                        Text(title)
                            .font(.title.bold())
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("guide.title")
                        if let subtitle {
                            Text(subtitle)
                                .font(.body)
                                .foregroundStyle(.palette(.inkSecondary))
                                .multilineTextAlignment(.center)
                        }
                    }
                }
                content
                if panelScrollsWithContent { panelUnlessEditing }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { bottomPanel }
        .navigationTitle("Add Host")
        .navigationSubtitle(Text("Step \(model.progress.position) of \(model.progress.total)"))
        #if os(iOS)
        // 完成頁沒有上一步(主機已存好),只有「Done」。
        .navigationBarBackButtonHidden(step == .finished)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(iOS)
        .toolbar { toolbar }
        #endif
        .navigationDestination(isPresented: nextPagePresented) {
            AddHostGuidePage(model: model, page: page + 1, actions: actions)
        }
        .navigationDestination(isPresented: $showRelaySetup) {
            if let relay = model.relaySetup {
                RelaySetupView(model: relay) { host in
                    // 登記主機後離開引導:中繼配對核准後「完成」不能停在原頁(返回鈕在核准後是隱藏的)。
                    actions.onAdded(host)
                    Task {
                        // herdr 還沒好就回到引導的「還差一步」(#1580),否則照舊離開。
                        if await model.adoptRelayHost(host) { showRelaySetup = false } else { actions.onSaved(host) }
                    }
                }
            }
        }
        // 進到測試連線那頁就開始測;失敗後按「再試一次」。
        .task(id: step) {
            if step == .pair, model.hasManualAddress { manualExpanded = true }
            if step == .test, model.phase == .editing, !model.awaitsTestConfirmation { await model.testConnection() }
            if step == .keySetup { await model.loadDeviceKey() }
            if step == .finished { await model.loadNotificationOffer() }
        }
        // 「還差一步」只在前景輪詢;好了自動往下。
        .task(id: ToolSetupRun(isActive: step == .herdrSetup && scenePhase == .active, chosen: model.chosenToolID, attempt: model.toolReadAttempt)) {
            if step == .herdrSetup, scenePhase == .active { await model.runHerdrSetup() }
        }
        .sheet(isPresented: $scanning) {
            PairingCodeScannerView(source: scanSource) { model.applyScannedCode($0) }
                .interruptionTask()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide")
    }

    // MARK: - 導覽

    #if os(iOS)
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // 數字鍵盤(Port)與多行私鑰沒有能收鍵盤的 return,所以鍵盤上方放「完成」(#312,同主機編輯頁)。
        ToolbarItemGroup(placement: .keyboard) {
            Button("Done") { focus = nil }
                .accessibilityIdentifier("guide.keyboardDone")
            Spacer()
            keyboardAdvance
        }
    }

    /// 鍵盤升起時底部面板收起(#812),往下一步的主要動作改放鍵盤上方,識別碼仍是 `guide.next`。
    @ViewBuilder
    private var keyboardAdvance: some View {
        switch step {
        case .pair, .details, .publicAddress:
            Button("Next") { focus = nil; model.advance() }
                .disabled(!model.canAdvance)
                .accessibilityIdentifier("guide.next")
        case .credential, .keySetup:
            Button("Test Connection") { focus = nil; model.advance() }
                .disabled(!model.canAdvance)
                .accessibilityIdentifier("guide.next")
        default:
            EmptyView()
        }
    }
    #endif

    /// 這一頁的下一頁是否疊著:疊著就是 `model.pages` 比這一頁多。系統返回(按鈕或左緣滑回)把它設成 false 時就是回上一步;
    /// 完成頁沒有上一步,滑回等於按 Done。
    private var nextPagePresented: Binding<Bool> {
        Binding(
            get: { model.pages.count > page + 1 },
            set: { presented in
                guard !presented else { return }
                focus = nil
                expandedHelp = nil
                while model.pages.count > page + 1, model.canGoBack { model.back() }
                if model.pages.count > page + 1, let host = model.savedHost { actions.onSaved(host) }
            })
    }

    /// 這一頁問的那一步(往上疊的頁不會因為 model 往前走而換內容)。
    private var step: AddHostGuideModel.Step {
        model.pages.indices.contains(page) ? model.pages[page] : model.step
    }

    private var showsOnlyVerificationCode: Bool { step == .test && model.phase.isAwaitingApproval }

    private func back() {
        focus = nil
        expandedHelp = nil
        model.back()
    }

    // MARK: - 標題與圖示

    private var hero: some View {
        Image(systemName: heroSymbol)
            .font(.system(size: 38, weight: .semibold))
            .foregroundStyle(.palette(.ink))
            .frame(width: 84, height: 84)
            .surfaceMark(.well, in: .rect(cornerRadius: 26))
            .padding(.top, 12)
            .accessibilityHidden(true)
    }

    private var heroSymbol: String {
        switch step {
        case .kind: "link"
        case .install: "square.and.arrow.down"
        case .pair: "qrcode.viewfinder"
        case .networkScope: "house"
        case .awayMethod, .publicAddress: "globe"
        case .publicSetup: "wifi.router"
        case .system: "desktopcomputer"
        case .sshMethod: "lock.shield"
        case .enable: "terminal"
        case .location: "wifi"
        case .login: "person.crop.circle"
        case .credential: "lock"
        case .keySetup: "key"
        case .details: "text.cursor"
        case .test: "antenna.radiowaves.left.and.right"
        case .hostService: "arrow.down.circle"
        case .herdrSetup: "wrench.and.screwdriver"
        case .finished: "checkmark.circle.fill"
        }
    }

    private var title: LocalizedStringKey {
        switch step {
        case .kind: "How do you want to connect to your host?"
        case .system: "What kind of host is it?"
        case .install: "Install the Purrdr host service"
        case .pair: "Pair this iPhone with the host"
        case .networkScope: "Where will you use this host?"
        case .awayMethod: "How do you want to connect when you’re away?"
        case .publicAddress: "What’s the public address?"
        case .publicSetup: "Finish on the host"
        case .sshMethod: model.system == .windows ? "Windows uses SSH" : "Pick a kind of SSH"
        case .enable: "Let the host accept connections"
        case .details: "Which host and which account?"
        case .location: "Where will you connect from?"
        case .login: "How do you sign in?"
        case .credential: model.authentication == .importedKey ? "Paste your private key" : "Type your password"
        case .keySetup: "Let this device in"
        case .test: testTitle
        case .hostService: "Set Up This Host"
        case .herdrSetup: "One More Step"
        case .finished: "You’re connected"
        }
    }

    private var testTitle: LocalizedStringKey {
        switch model.phase {
        case .confirmHostKey: "First time connecting to this host"
        case .confirmTLSFingerprint: "Trust this host’s TLS key?"
        case .needsUpdate where model.canSave: "Connected"
        case .failed, .needsUpdate, .restartServerRequired: "Couldn’t connect"
        case .hostKeyChanged: "This host looks different"
        case .tested, .connected: "Connected"
        default: "Connecting…"
        }
    }

    private var subtitle: LocalizedStringKey? {
        switch step {
        case .system: "Pick the host your agents run on."
        case .networkScope: "This address only works on the same network as the host."
        case .publicAddress: "The public IP or domain name of the network the host is on."
        case .sshMethod where model.system == .windows: "It’s built into Windows. You only need to turn it on."
        case .finished: "\(model.savedHost?.name ?? "") was added."
        default: nil
        }
    }

    // MARK: - 內容層(不用玻璃)

    @ViewBuilder
    private var content: some View {
        switch step {
        case .install:
            HostInstallStepsView(system: installSystem, connection: .https)
        case .pair:
            VStack(spacing: GuideMetrics.cardSpacing) {
                if model.showsPairingRoute {
                    HostPairingRouteChoice(selection: $model.pairingRoute)
                    if model.pairingRoute == .ownAddress { ownAddressField }
                }
                instructions(model.pairInstructions)
                manualPairing
                Link(destination: PurrdrLinks.hostServicePairing(prefersChinese: Locale.current.language.languageCode?.identifier == "zh")) {
                    Label("Full Instructions on the Website", systemImage: "safari")
                        .font(.footnote)
                        .foregroundStyle(.palette(.accentText))
                        .keepsIconColor()
                }
                .accessibilityIdentifier("guide.pairingHelp")
                .id(Self.pairBottomID)
            }
        case .networkScope:
            Text(verbatim: model.pairAddress)
                .font(.purrdr(.inlineCode(of: .title3)))
                .textSelection(.enabled)
                .accessibilityIdentifier("guide.target")
        case .publicAddress:
            publicAddressField
        case .publicSetup:
            instructions(model.publicSetupInstructions)
        case .enable:
            instructions(model.enableInstructions)
        case .details:
            detailsFields
        case .credential:
            credentialField
        case .keySetup:
            keySetup
        case .test:
            testContent
        case .herdrSetup:
            toolSetup
        case .finished:
            finishedContent
        case .kind, .system, .sshMethod, .location, .login, .hostService, .awayMethod:
            EmptyView()
        }
    }

    /// 「還差一步」:依主機上的工具,代為安裝、給連接步驟,或請使用者選一個(#1716)。
    @ViewBuilder
    private var toolSetup: some View {
        switch model.toolPage {
        case .unreadable:
            VStack(spacing: 16) {
                Text("Couldn’t check the tools on your host.")
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("guide.tool.unreadable")
                Button("Try Again") { model.retryToolRead() }
                    .secondaryInlineButton()
                    .accessibilityIdentifier("guide.tool.retry")
            }
        case .choose(let tools):
            ToolChoiceButtons(tools: tools) { model.chooseTool($0) }
        case .connect(let tool):
            let guide = ADEGuide(tool, system: model.toolSystem)
            VStack(spacing: 16) {
                Text(verbatim: guide.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("guide.tool.headline")
                instructions(guide.steps)
                chooseAnotherButton
            }
        case .purrdr, nil:
            VStack(spacing: 16) {
                if let herdr = model.herdrSetup {
                    HerdrSetupContent(model: herdr)
                } else {
                    RowsSkeleton(identifier: "guide.tool.loading")
                }
                chooseAnotherButton
            }
        }
    }

    @ViewBuilder
    private var chooseAnotherButton: some View {
        if model.chosenToolID != nil {
            Button("Choose Another Tool") { model.chooseAnotherTool() }
                .secondaryInlineButton()
                .accessibilityIdentifier("guide.tool.another")
        }
    }

    /// 安裝頁選的系統就是引導的系統(之後的步驟跟著它)。
    private var installSystem: Binding<HostOperatingSystem> {
        Binding(get: { model.system ?? .macOS }, set: { model.correctSystem($0) })
    }

    private var manualPairing: some View {
        DisclosureGroup(isExpanded: $manualExpanded) {
            VStack(spacing: 12) {
                pairField(.pairAddress, label: "IP or URL", text: $model.pairAddress, prompt: "studio.tail1234.ts.net")
                if model.pairAddressNeedsHTTPS {
                    Text("The address needs to be https.")
                        .font(.footnote)
                        .foregroundStyle(.palette(.destructive))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("addHostGuide.addressNeedsHTTPS")
                }
                pairField(.pairPort, label: "Port", text: $model.pairPort, prompt: "443", numeric: true)
                pairField(.pairingCode, label: "Pairing Code", text: $model.pairingCode, prompt: "K7QM-2XPA", uppercase: true)
            }
            .padding(.top, 10)
        } label: {
            Text("Enter It Manually").foregroundStyle(.palette(.ink))
        }
        .guideCard()
    }

    private var ownAddressField: some View {
        VStack(alignment: .leading, spacing: 10) {
            pairField(.ownAddress, label: "Domain name or IP", text: $model.ownAddress, prompt: "192.168.1.20")
            if let problem = model.ownAddressProblem, problem != .invalid || focus != .ownAddress {
                Text(verbatim: HostOwnAddressText.problem(problem))
                    .font(.footnote)
                    .foregroundStyle(.palette(.destructive))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("guide.ownAddress.problem")
            } else if let hint = model.stepsHint {
                Text(verbatim: hint)
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .guideCard()
    }

    private var publicAddressField: some View {
        VStack(alignment: .leading, spacing: 10) {
            pairField(.publicAddress, label: "Public IP or domain name", text: $model.publicAddress, prompt: "203.0.113.5")
            if let problem = model.publicAddressProblem, problem != .invalid || focus != .publicAddress {
                Text(verbatim: problem.text)
                    .font(.footnote)
                    .foregroundStyle(.palette(.destructive))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("guide.publicAddress.problem")
            }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    Text("On a device using the host’s network, search the web for “what is my IP”, then type the numbers here.")
                    Text("Many home networks get a new number from time to time. If it changes, set this up again.")
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            } label: {
                Text("How do I find this?").foregroundStyle(.palette(.ink))
            }
            .font(.footnote)
            .accessibilityIdentifier("guide.help.publicAddress")
        }
        .guideCard()
    }

    private func pairField(
        _ field: AddHostGuideModel.Field, label: LocalizedStringKey, text: Binding<String>, prompt: String, numeric: Bool = false,
        uppercase: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
            TextField(label, text: text, prompt: Text(verbatim: prompt))
                .inputFieldTint()
                .font(.title3)
                #if os(iOS)
                .keyboardType(numeric ? .numberPad : .asciiCapable)
                .textInputAutocapitalization(uppercase ? .characters : .never)
                #endif
                .autocorrectionDisabled()
                .focused($focus, equals: field)
                .submitLabel(field.next == nil ? .done : .next)
                .onSubmit { focus = field.next }
                // 配對碼是大寫字母(#236、HIG TF-1):小寫鍵入的字變成大寫。
                .onChange(of: text.wrappedValue) { _, value in
                    if uppercase, value != value.uppercased() { text.wrappedValue = value.uppercased() }
                }
                .accessibilityIdentifier("guide.field.\(identifier(field))")
        }
        .id(field)
    }

    private func instructions(_ steps: [AddHostGuideInstruction]) -> some View {
        InstructionSteps(steps: steps)
    }

    private var detailsFields: some View {
        VStack(spacing: GuideMetrics.cardSpacing) {
            if let notice = model.detailsNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("guide.notice")
            }
            detailField(.address, label: "Host name or IP", text: $model.address, prompt: "studio-mac", numeric: false)
            detailField(.port, label: "Port", text: $model.port, prompt: "22", numeric: true)
            detailField(.username, label: "Account", text: $model.username, prompt: "ray", numeric: false)
        }
    }

    @ViewBuilder
    private var credentialField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.credentialPrompt)
                .font(.body)
            if model.authentication == .importedKey {
                TextEditor(text: $model.privateKey)
                    .inputFieldTint()
                    .font(.purrdr(.command))
                    .frame(minHeight: 140)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .focused($focus, equals: .privateKey)
                    .accessibilityIdentifier("guide.field.privateKey")
                if let problem = model.privateKeyProblem {
                    ErrorLabel(problem.text, area: "AddHostGuideView", error: problem.descriptor)
                        .accessibilityIdentifier("guide.keyProblem")
                    if model.privateKeyOffersDeviceKey {
                        Button("Use This Device’s Key Instead") { model.useDeviceKeyInstead() }
                            .accessibilityIdentifier("guide.useDeviceKey")
                    }
                }
            } else {
                SecureField("Password", text: $model.password)
                    .inputFieldTint()
                    .font(.title3)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                    .accessibilityIdentifier("guide.field.password")
            }
        }
        .guideCard()
        .id(model.authentication == .importedKey ? AddHostGuideModel.Field.privateKey : .password)
    }

    /// 金鑰三步:打開終端機並貼上指令,回來測試連線。
    @ViewBuilder
    private var keySetup: some View {
        if let problem = model.deviceKeyProblem, model.devicePublicKey == nil {
            ErrorLabel(problem.text, area: "AddHostGuideView", error: problem.descriptor)
                .padding(.top, 24)
                .accessibilityIdentifier("guide.deviceKeyProblem")
        } else if model.devicePublicKey == nil {
            RowsSkeleton(identifier: "guide.deviceKey.loading")
                .padding(.top, 24)
        } else {
            instructions(
                model.keyInstructions
                    + [AddHostGuideInstruction(text: String(localized: "Come back here and tap Test Connection."))])
        }
    }

    private func detailField(
        _ field: AddHostGuideModel.Field, label: LocalizedStringKey, text: Binding<String>, prompt: String, numeric: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
            TextField(label, text: text, prompt: Text(verbatim: prompt))
                .inputFieldTint()
                .font(.title3)
                #if os(iOS)
                .keyboardType(numeric ? .numberPad : .asciiCapable)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .focused($focus, equals: field)
                .submitLabel(field.next == nil ? .done : .next)
                .onSubmit { focus = field.next }
                .accessibilityIdentifier("guide.field.\(identifier(field))")
            if let help = model.help(for: field) {
                DisclosureGroup(
                    isExpanded: Binding(get: { expandedHelp == field }, set: { expandedHelp = $0 ? field : nil })
                ) {
                    InstructionView(instruction: help)
                        .padding(.top, 6)
                } label: {
                    // DisclosureGroup 的標籤繼承主色(tint),要明確指定文字色。
                    Text("How do I find this?").foregroundStyle(.palette(.ink))
                }
                .font(.footnote)
                .accessibilityIdentifier("guide.help.\(identifier(field))")
            }
        }
        .guideCard()
        .id(field)
    }

    private func identifier(_ field: AddHostGuideModel.Field) -> String {
        switch field {
        case .address: "address"
        case .port: "port"
        case .username: "username"
        case .pairAddress: "pairAddress"
        case .pairPort: "pairPort"
        case .pairingCode: "pairingCode"
        case .ownAddress: "ownAddress"
        case .password: "password"
        case .privateKey: "privateKey"
        case .publicAddress: "publicAddress"
        }
    }

    @ViewBuilder
    private var testContent: some View {
        if model.awaitsTestConfirmation {
            Text(verbatim: model.connectionTarget)
                .font(.purrdr(.inlineCode(of: .title3)))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("guide.target")
        } else {
            testResult
        }
    }

    @ViewBuilder
    private var testResult: some View {
        switch model.phase {
        case .confirmHostKey(let fingerprint):
            VStack(alignment: .leading, spacing: 12) {
                Text("Purrdr will warn you if this host’s identity ever changes.")
                    .font(.body)
                DisclosureGroup("Details") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: fingerprint.description)
                            .font(.purrdr(.identifier))
                            .textSelection(.enabled)
                            .accessibilityIdentifier("guide.fingerprint")
                        InstructionView(
                            instruction: AddHostGuideInstruction(
                                text: String(localized: "To compare, run this on that host:"),
                                command: HostKeyFingerprint.compareCommand(on: model.system)))
                    }
                    .padding(.top, 6)
                }
                .font(.footnote)
            }
            .guideCard()
        case .confirmTLSFingerprint(let fingerprint):
            TLSFingerprintTrustContent(fingerprint: fingerprint, idPrefix: "guide")
                .guideCard()
        case .hostKeyChanged(let presented, let pinned):
            ErrorLabel(String(localized: "This host’s identity is different from the one you trusted before. Someone may be intercepting the connection. Don’t continue unless you changed this host yourself."), area: "AddHostGuideView", error: SSHConnectionError.hostKeyChanged(presented: presented, pinned: pinned))
                .accessibilityIdentifier("guide.result")
        case .failed(let message):
            ConnectionFailureView(
                message: message, diagnosis: model.failureDiagnosis, details: model.failureDetails,
                area: "AddHostGuideView", idPrefix: "guide")
        case .needsUpdate(let version) where model.herdrUpdate != nil:
            VStack(alignment: .leading, spacing: 12) {
                ErrorLabel(String(localized: "herdr on that host is too old."), area: "AddHostGuideView", error: HostProbeError.herdrOutdated(version))
                    .accessibilityIdentifier("guide.result")
                if let update = model.herdrUpdate { HerdrRemoteUpdateContent(model: update) }
                Text("If it asks you to restart herdr, do that first. Then test the connection again.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
            }
            .guideCard()
        case .needsUpdate(let version):
            ErrorLabel(HerdrTooOldText(phase: model.phase, canSave: model.canSave)?.message ?? String(localized: "herdr on that host is too old. Update herdr there, then try again."), area: "AddHostGuideView", error: HostProbeError.herdrOutdated(version))
                .accessibilityIdentifier("guide.result")
        case .restartServerRequired:
            ErrorLabel(String(localized: "herdr is updated. Restart herdr on that host, then try again."), area: "AddHostGuideView", error: ErrorDescriptor(category: "HerdrUpdateOutcome", code: "restartServerRequired"))
                .accessibilityIdentifier("guide.result")
        case .tested(let report):
            (report.herdrVersion.map { Text("herdr \($0.description) · \(report.operatingSystem.displayName)") }
                ?? Text(verbatim: report.missingHerdrText))
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityIdentifier("guide.result")
        case .connected(let check):
            (check.herdrVersion.map { Text(verbatim: "herdr \($0)") } ?? Text("herdr isn’t ready yet"))
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityIdentifier("guide.result")
        case .awaitingApproval(let code):
            DeviceApprovalWaitingContent(code: code)
                .padding(.top, 16)
        default:
            ProgressView()
                .controlSize(.large)
                .padding(.top, 24)
                .accessibilityIdentifier("guide.testing")
        }
    }

    /// 最後一頁:登入了給這台主機的通知開關,沒登入就一行登入提示;SSH 主機另提主機服務。都不擋完成。
    @ViewBuilder
    private var finishedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.suggestsAgent {
                Text(verbatim: HerdrSetupText.installAgent)
                    .accessibilityIdentifier("guide.installAgent")
            }
            switch model.notificationOffer {
            case .toggle?:
                if let host = model.savedHost, let push = actions.hostPush(host.id) {
                    // 不用 List(它沒有自適應內容的高度):一般卡片列,隨字級長高(#727)。
                    let note = model.notificationNote(support: push.support, isReadOnly: push.isReadOnly, isOn: push.model.state == .on)
                    VStack(alignment: .leading, spacing: 12) {
                        HostPushRow(push: push, pair: actions.onPair)
                            .frame(minHeight: 44)
                            .guideCard()
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("guide.notifications")
                        if let note {
                            Text(verbatim: note.text)
                                .font(.footnote)
                                .foregroundStyle(.palette(.inkSecondary))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("guide.notifications.hint")
                        }
                        if push.model.state == .on {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Notification Types")
                                    .font(.footnote)
                                    .foregroundStyle(.palette(.inkSecondary))
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityIdentifier("guide.notifications.kinds")
                                PushKindToggles(push: push)
                            }
                            .guideCard()
                        }
                    }
                }
            case .signIn?:
                Button {
                    if let url = URL(string: "\(TopNavigationModel.urlScheme)://settings") { openURL(url) }
                } label: {
                    Label("Want notifications? Sign in", systemImage: "bell.badge")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("guide.signIn")
                Text(verbatim: AddHostGuideModel.NotificationNote.signInRequired.text)
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("guide.notifications.hint")
            case nil:
                EmptyView()
            }
            if model.suggestsHostService {
                Label(
                    "Want stuck alerts? You can also install the host service on that host.",
                    systemImage: "lock.shield")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .keepsIconColor()
                    .accessibilityIdentifier("guide.hostServiceHint")
            }
        }
        .hostPushConfirmation(model.savedHost.flatMap { actions.hostPush($0.id) }.map { [$0] } ?? [])
    }

    // MARK: - 底部玻璃面板(控制層)

    /// 長說明的兩頁(安裝、配對)在最大字級時,固定在底部的面板會蓋掉大半畫面:改放在內容最後、跟著捲(同中繼引導)。
    private var panelScrollsWithContent: Bool {
        guard dynamicTypeSize.isAccessibilitySize else { return false }
        return switch step {
        case .install, .pair, .networkScope, .awayMethod, .publicSetup, .herdrSetup: true
        case .test: model.phase.isConfirmingTLSFingerprint
        default: false
        }
    }

    /// 固定在底部的面板;跟著內容捲的頁面這裡是空的。
    @ViewBuilder
    private var bottomPanel: some View {
        if !panelScrollsWithContent { panelUnlessEditing }
    }

    @ViewBuilder
    private var panelUnlessEditing: some View {
        // 欄位聚焦(鍵盤升起)時收起,面板才不蓋住欄位、也不和鍵盤上的「完成」重疊(#812)。
        if AddHostGuideModel.showsBottomPanel(editing: focus) {
            glassPanel
        }
    }

    private var glassPanel: some View {
        GlassEffectContainer {
            // 大字級時選項比螢幕高:放得下就照原樣,放不下改成面板內捲動。
            // 不用 ViewThatFits(#1204):Xcode 27.0 的 Dynamic Type 稽核對它挑中的子樹會誤報 guide.next「字級部分不支援」。
            // 已排除是字級被固定:按鈕實際有放大(78pt、121pt、折行 183pt),且只拿掉 ViewThatFits 稽核就轉綠。
            // 不量測、不回寫狀態:fixedSize 取 ScrollView 的內容理想高度,frame(maxHeight:) 先把它限在 360,
            // 所以首幀就貼合內容,放不下才在面板內捲動。
            ScrollView { panelStack.frame(maxWidth: .infinity) }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: panelScrollsWithContent ? .infinity : 360)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
            .frame(maxWidth: 560)
            .glassEffect(.regular, in: .rect(cornerRadius: 32))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("guide.panel")
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity)
        }
    }

    private var sshOption: some View {
        let detail: LocalizedStringKey = model.recommendedKind == .ssh ? "Recommended · works on most hosts" : "Works on most hosts"
        return option("ssh", "SSH", detail: detail, symbol: "terminal") { model.choose(.ssh) }
    }

    private var httpsOption: some View {
        let detail: LocalizedStringKey = model.recommendedKind == .https
            ? "Recommended · Install the Purrdr host service for stuck alerts"
            : "Install the Purrdr host service for stuck alerts"
        return option("https", "HTTPS (Host Service)", detail: detail, symbol: "lock.shield") { model.choose(.https) }
    }

    private var tailscaleSSHDetail: LocalizedStringKey {
        model.badge(for: .tailscale) == .advanced
            ? "Advanced · needs the open-source tailscaled version on the Mac"
            : "Recommended · no password or key, works anywhere"
    }

    private var panelStack: some View {
        // 這些選項放在玻璃面板上(大字級時面板跟著內容捲,仍照玻璃上的樣式)。
        VStack(spacing: 10) { panelContent }
            .appContainer(.glass)
    }

    @ViewBuilder
    private var panelContent: some View {
        switch step {
        case .kind:
            ForEach(model.availableKinds, id: \.self) { kind in
                switch kind {
                case .https: httpsOption
                case .ssh: sshOption
                case .relay:
                    // 中繼模式(#1330):不需要登入或 Cloudflare 權杖(沒有中繼服務時引導部署)。
                    option(
                        "relay", "Relay Mode", detail: "Connect through your own relay. No Tailscale needed.",
                        symbol: "antenna.radiowaves.left.and.right"
                    ) {
                        model.choose(.relay)
                        showRelaySetup = true
                    }
                }
            }
        case .install:
            primary("I’ve Installed It", id: "guide.next", enabled: true) { model.advance() }
        case .pair:
            if scanSource.isAvailable {
                primary("Scan QR Code", id: "guide.scan", enabled: true) {
                    focus = nil
                    scanning = true
                }
                Button {
                    focus = nil
                    model.advance()
                } label: {
                    Text("Use What I Typed")
                }
                .secondaryInlineButton()
                .disabled(!model.canAdvance)
                .accessibilityIdentifier("guide.next")
            } else {
                primary("Next", id: "guide.next", enabled: model.canAdvance) {
                    focus = nil
                    model.advance()
                }
            }
        case .networkScope:
            option("sameNetwork", "Only at home", detail: "On the same Wi-Fi as that host", symbol: "house") { model.stayOnSameNetwork() }
            option("away", "Away from home too", detail: "Set this up now so it works everywhere", symbol: "globe") {
                model.connectFromAnywhere()
            }
        case .awayMethod:
            if model.offersRelaySetup {
                option(
                    "relay", "Relay Mode", detail: "Recommended · no router setup needed", symbol: "antenna.radiowaves.left.and.right"
                ) { showRelaySetup = true }
            }
            option(
                "publicAddress", "Set Up a Public Address", detail: "Needs a public IP or domain name, and access to your router",
                symbol: "wifi.router") { model.usePublicAddress() }
        case .publicSetup:
            if scanSource.isAvailable {
                primary("Scan QR Code", id: "guide.scan", enabled: true) { scanning = true }
                Button("Enter It Manually") { model.enterPublicPairing() }
                    .secondaryInlineButton()
                    .accessibilityIdentifier("guide.enterManually")
            } else {
                primary("Next", id: "guide.next", enabled: true) { model.enterPublicPairing() }
            }
        case .system:
            option("macOS", "Mac", symbol: "laptopcomputer") { model.choose(.macOS) }
            option("linux", "Linux", symbol: "server.rack") { model.choose(.linux) }
            option("windows", "Windows", symbol: "pc") { model.choose(.windows) }
        case .sshMethod:
            ForEach(model.availableSSHMethods, id: \.self) { method in
                switch method {
                case .tailscale:
                    option(
                        "tailscale", "Tailscale SSH", detail: tailscaleSSHDetail,
                        symbol: "sparkles") { model.choose(.tailscale) }
                case .native:
                    option(
                        "native", "SSH",
                        detail: "Sign in with an account and password or key", symbol: "terminal") { model.choose(.native) }
                }
            }
        case .enable:
            primary("I’ve Turned It On", id: "guide.next", enabled: model.canAdvance) { model.advance() }
        case .location:
            option("home", "Only at home", detail: "On the same Wi-Fi as that host", symbol: "house") { model.choose(.home) }
            option(
                "tailscale", "Anywhere, with Tailscale", detail: "Recommended when you’re away from home",
                symbol: "sparkles") { model.choose(.viaTailscale) }
            option(
                "outside", "Anywhere, with a public address", detail: "A public IP or domain name of that host",
                symbol: "globe") { model.choose(.outside) }
        case .login:
            option("password", "Password", detail: "The password you use to sign in to that host", symbol: "textformat.abc") {
                model.choose(authentication: .password)
            }
            option("deviceKey", "Key", detail: "Use a key made by this device", symbol: "key") {
                model.choose(authentication: .deviceKey)
            }
            // 進階的登入方式預設收起,點開才顯示(HIG Disclosure controls)。
            DisclosureGroup("Other Ways", isExpanded: $showOtherWays) {
                Button("Import a Key You Already Have") { model.choose(authentication: .importedKey) }
                    .secondaryInlineButton()
                    .accessibilityIdentifier("guide.option.importedKey")
            }
            .font(.footnote)
        case .credential, .keySetup:
            primary("Test Connection", id: "guide.next", enabled: model.canAdvance) { model.advance() }
        case .details, .publicAddress:
            primary("Next", id: "guide.next", enabled: model.canAdvance) {
                focus = nil
                model.advance()
            }
        case .test:
            testPanel
        case .hostService:
            EmptyView()
        case .herdrSetup:
            Button(model.toolPage == .purrdr ? "Install Later" : "Set Up Later") { model.postponeHerdrSetup() }
                .secondaryInlineButton()
                .accessibilityIdentifier("guide.herdrLater")
        case .finished:
            primary("Done", id: "guide.done", enabled: true) {
                if let host = model.savedHost { actions.onSaved(host) }
            }
        }
    }

    private var saveButton: some View {
        primary("Add This Host", id: "guide.save", enabled: true) {
            if let host = model.save() { actions.onAdded(host) }
        }
    }

    @ViewBuilder
    private var testPanel: some View {
        if model.awaitsTestConfirmation {
            primary("Test Connection", id: "guide.confirmTest", enabled: true) { Task { await model.testConnection() } }
        } else {
            testPanelResult
        }
    }

    @ViewBuilder
    private var testPanelResult: some View {
        switch model.phase {
        case .confirmHostKey:
            Text("Trust this host?")
                .font(.headline)
            primary("Trust", id: "guide.trust", enabled: true) { Task { await model.trustHostKey() } }
            Button("Cancel") { back() }
                .barSecondaryButton()
                .accessibilityIdentifier("guide.trustCancel")
        case .confirmTLSFingerprint:
            Text("Trust this host’s TLS key?")
                .font(.headline)
            primary("Trust", id: "guide.trustTLS", enabled: true) { Task { await model.trustTLSFingerprint() } }
            Button("Cancel") {
                model.declineTLSFingerprint()
                back()
            }
                .barSecondaryButton()
                .accessibilityIdentifier("guide.trustTLSCancel")
        case .tested, .connected:
            saveButton
        case .needsUpdate where model.canSave:
            // herdr 太舊仍可加入:其他工具照常能用,更新之後在主機頁做。
            saveButton
            Button("Try Again") { Task { await model.testConnection() } }
                .barSecondaryButton()
                .accessibilityIdentifier("guide.retry")
        case .hostKeyChanged:
            primary("Go Back", id: "guide.back.changed", enabled: true) { back() }
        case .failed where model.failureNeedsNewCode:
            primary("Get a New Code", id: "guide.newCode", enabled: true) { model.returnToPairing() }
        case .failed, .needsUpdate, .restartServerRequired:
            primary("Try Again", id: "guide.retry", enabled: true) { Task { await model.testConnection() } }
        default:
            // 連線中不放停用的主要按鈕(#726):畫面中間已有進度,底部只留可以按的「取消」。
            ConnectionCancelButton(identifier: "guide.connectingCancel") { back() }
        }
    }

    private func primary(
        _ title: LocalizedStringKey, id: String, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
        }
        .primaryInlineButton()
        .disabled(!enabled)
        .accessibilityIdentifier(id)
    }

    /// 玻璃面板裡的選項:圓角到底的膠囊，點了就進下一頁。
    private func option(
        _ id: String, _ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, symbol: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.headline)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(.palette(.ink))
                    .frame(width: 36, height: 36)
                    .surfaceMark(.chip, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.palette(.inkSecondary))
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .padding(.leading, 10)
            .padding(.trailing, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceMark(.base, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("guide.option.\(id)")
    }
}

/// 一步的說明:一句話，可帶指令(拷貝、分享到電腦)或連結(開啟、分享到電腦)。
struct InstructionView: View {
    let instruction: AddHostGuideInstruction
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 最大幾級字時兩顆按鈕上下排,並排會擠成一字一行。
    private var buttonRow: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: InlineButtonSpacing.betweenButtons))
            : AnyLayout(HStackLayout(spacing: InlineButtonSpacing.betweenButtons))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(instruction.text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            if let command = instruction.command {
                Text(verbatim: command)
                    .font(.purrdr(.command))
                    .textSelection(.enabled)
                    .commandBox()
                    .accessibilityIdentifier("guide.command")
                buttonRow {
                    Button("Copy", systemImage: "document.on.document") { Clipboard.copy(command) }
                        .accessibilityLabel(Text("Copy \(command)"))
                        .accessibilityIdentifier("guide.copy")
                    ShareLink(item: command) {
                        Label("Share to Host", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("guide.share")
                }
                .secondaryInlineButton(size: .compact)
            }
            if let link = instruction.link {
                buttonRow {
                    Link(destination: link) {
                        Label(instruction.linkTitle ?? String(localized: "Open"), systemImage: "safari")
                    }
                    .accessibilityIdentifier("guide.link")
                    ShareLink(item: link) {
                        Label("Share to Host", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("guide.shareLink")
                }
                .secondaryInlineButton(size: .compact)
            }
        }
    }
}

/// 「還差一步」的工作要不要重跑:回到前景、或使用者換了選的工具。
/// herdr 太舊但主機可以先加入(SSH):標題、內文、按鈕說同一件事。
struct HerdrTooOldText {
    var title = String(localized: "Connected")
    var message = String(localized: "herdr on that host is too old. You can add the host now and update herdr there later.")

    init?(phase: HostConnectionPhase, canSave: Bool) {
        guard case .needsUpdate = phase, canSave else { return nil }
    }
}

private struct ToolSetupRun: Equatable {
    let isActive: Bool
    let chosen: String?
    let attempt: Int
}
