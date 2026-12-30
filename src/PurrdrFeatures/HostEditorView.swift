import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 新增主機,或已存主機的「連線設定」(行為規格 F1.2、§8.2、§8.3;HIG 檢核 20.3;#742)。
///
/// 儲存前必須通過連線測試;第一次連線以 alert 確認 host key 指紋;herdr 過舊時確認後更新。
/// OpenSSH 主機可用這支裝置的金鑰(三步在同一頁)、匯入的私鑰或密碼登入。
/// 順序(#346):名稱與圖示(最上面)→ 連線方式(勾選列)→ 位址／Port／帳號 → 登入方式 → 詳細資訊 → 測試連線;輸入值一律靠左。
/// HTTPS 主機填位址、Port 與配對碼;配對碼旁的掃描鈕開 app 內相機掃主機配對指令的 QR code。
struct HostEditorView<Bottom: View>: View {
    @State private var model: HostEditorModel
        @State private var scanning = false
    @State private var showsAdvanced = false
    /// 鍵盤焦點所在的欄位(#312):return 依畫面順序往下，「完成」與捲動收起鍵盤。
    @FocusState private var focus: HostEditorModel.InputField?
    /// 私鑰欄在畫面上的位置(全域座標),拖動起點在裡面時不收鍵盤。
    @State private var privateKeyFrame = CGRect.null
    @Environment(\.pairingCodeScanSource) private var scanSource
    let onSaved: (HostConfiguration) -> Void
    /// 只改了圖示就儲存：主機設定沒變，不必重新連線。
    let onIconSaved: () -> Void
    /// 名稱與圖示在表單最上面(新增與匯入用);已存主機的「連線設定」頁不顯示(名稱與圖示在主機首頁改,#742)。
    let showsIdentity: Bool
    /// 連線方式頁的新增／編輯 sheet(#1269):左上是關閉鈕(有未存修改先確認),不是系統返回鈕。
    let isSheet: Bool
    let addition: ConnectionAddition?
    let onCancelAddition: (() -> Void)?
    /// 表單最下方多放的一段(連線編輯頁的「刪除連線」,#1493)。
    let bottomSection: Bottom

    init(
        model: HostEditorModel, showsIdentity: Bool = true, isSheet: Bool = false,
        addition: ConnectionAddition? = nil, onCancelAddition: (() -> Void)? = nil,
        onSaved: @escaping (HostConfiguration) -> Void, onIconSaved: @escaping () -> Void,
        @ViewBuilder bottomSection: () -> Bottom
    ) {
        _model = State(initialValue: model)
        self.showsIdentity = showsIdentity
        self.isSheet = isSheet
        self.addition = addition
        self.onCancelAddition = onCancelAddition
        self.bottomSection = bottomSection()
        // 有自訂 herdr 設定的主機一打開就看得到。
        _showsAdvanced = State(initialValue: model.detailsExpandedInitially)
        self.onSaved = onSaved
        self.onIconSaved = onIconSaved
    }

    var body: some View {
        ScrollViewReader { proxy in
            form
                // 焦點移到的欄位(return 跳到下一個)捲到看得見的地方。
                .onChange(of: focus) { _, field in
                    guard let field else { return }
                    withAnimation { proxy.scrollTo(field) }
                }
        }
    }

    private var form: some View {
        Form {
            Group {
                if showsIdentity {
                    Section {
                        field("Name", text: $model.name, prompt: "Studio Mac", identifier: "name", focus: .name)
                    } header: {
                        Text("Host")
                            .foregroundStyle(.palette(.inkSecondary))
                    }

                    Section {
                        HostIconGrid(selection: $model.icon)
                    } header: {
                        Text("Icon")
                            .foregroundStyle(.palette(.inkSecondary))
                    }
                }

                // 編輯既有的一組時不列連線方式三選一、也沒有「先前使用」(#1375)。
                if model.showsConnectionMethodChoice {
                    connectionMethodSection
                    if !model.previousConnectionMethods.isEmpty { previousConnectionSection }
                }

                if model.connectionMethod == .relay {
                    relaySection
                } else if let method = model.connectionMethod {
                    connectionSection(method)
                    if model.connectionFields.contains(.pairingCode) {
                        pairingSection
                    }
                    if model.connectionFields.contains(.signIn) {
                        signInSection
                    }
                    if model.connectionFields.contains(.advanced) {
                        advancedSection
                    }
                }

                // 中繼模式沒有連線測試:啟用有自己的主要按鈕,已存的中繼主機只能改名稱與圖示(#1045)。
                if model.connectionMethod != nil, model.connectionMethod != .relay {
                    Section {
                        testStatus
                    }
                }

                bottomSection
            }
            .listRow()
        }
        .appGroupedList()
        // 捲動表單就收起鍵盤(#312):`.interactively` 只在手指拖進鍵盤時才收，往下捲看下面的按鈕時鍵盤仍擋著。
        // 數字鍵盤與多行私鑰沒有能收鍵盤的 return,另有鍵盤上方的「完成」。
        .scrollDismissesKeyboard(.immediately)
        // 這個 Form(sheet 裡、有 refreshable)在 iOS 26 上 `.scrollDismissesKeyboard` 不起作用(UI 測試實測),
        // 所以垂直拖動時自己清掉焦點;最短距離避開點按。
        .simultaneousGesture(
            DragGesture(minimumDistance: 24, coordinateSpace: .global).onChanged { drag in
                guard focus != nil, abs(drag.translation.height) > abs(drag.translation.width) else { return }
                // 從私鑰欄(多行輸入)開始的拖動是在欄內捲動或選字，不收鍵盤(#312、#329)。
                guard !privateKeyFrame.contains(drag.startLocation) else { return }
                focus = nil
            })
        .sheet(isPresented: $scanning, onDismiss: { Task { await model.scannerClosed() } }) {
            PairingCodeScannerView(source: scanSource) { model.applyScannedCode($0) }
                .interruptionTask()
        }
        .navigationDestination(isPresented: testPagePresented) { HostConnectionTestPage(model: model) }
        .onChange(of: model.phase, initial: true) { finishAdditionWhenConnected() }
        .navigationTitle(model.isAddingConnection ? "Add Connection Method" : (model.isEditing ? "Connection Settings" : "Add Host"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // 左上是系統返回鈕;有沒存的修改時,離開前先問要不要放棄(#622)。
        .modifier(EditorDismissal(isSheet: isSheet && addition == nil, hasChanges: addition == nil && model.hasChanges))
        // 離開畫面(返回、存好):配對拿到但沒存下的權杖請主機撤銷;存好的不受影響。
        .onDisappear { model.formClosed() }
        .toolbar {
            if let addition {
                SheetCloseToolbar(title: "Cancel", identifier: "connectionAddition.cancel") {
                    addition.cancel()
                    onCancelAddition?()
                }
            }
            #if os(iOS)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
                    .accessibilityIdentifier("hostEditor.keyboardDone")
            }
            #endif
            ModalConfirmToolbar(title: "Save", identifier: "hostEditor.save", isEnabled: model.canSave) {
                if let addition {
                    if let host = addition.save() { onSaved(host) }
                    return
                }
                // 只改名稱或圖示:主機設定沒變,不必重新連線。
                let changesOnlyAppearance = model.changesOnlyAppearance
                guard let host = model.save() else { return }
                if changesOnlyAppearance { onIconSaved() } else { onSaved(host) }
            }
        }
        .sheet(isPresented: presenting(\.isConfirmingHostKey)) {
            if case .confirmHostKey(let fingerprint) = model.phase {
                HostTrustView(
                    address: model.address, fingerprint: fingerprint, operatingSystem: model.hostOperatingSystem,
                    trust: { Task { await model.trustPresentedHostKey() } }, cancel: { model.dismissPrompt() })
                .interruptionTask()
            }
        }
        // 指紋變了:只能停下來,沒有「信任新的」。要重新連,得刪掉這台主機再新增。
        .alert("This Host’s Identity Changed", isPresented: presenting(\.isHostKeyChanged)) {
            Button("OK", role: .cancel) { model.dismissPrompt() }
        } message: {
            if case .hostKeyChanged(let presented, let pinned) = model.phase {
                Text("Purrdr stopped because this host no longer looks like the one you trusted before. This happens if it was reinstalled or reset, and also if someone is intercepting the connection. If you didn’t reinstall or reset it, don’t connect.\n\nIf you did, delete this host and add it again.\n\nKey now:\n\(presented.description)\n\nKey you trusted:\n\(pinned.description)")
            }
        }
        .alert("Update herdr?", isPresented: presentingOutdated) {
            if model.canUpdateHerdr {
                Button("Update") { Task { await model.updateHerdr() } }
                Button("Cancel", role: .cancel) { model.dismissPrompt() }
            } else {
                Button("OK", role: .cancel) { model.dismissPrompt() }
            }
        } message: {
            if case .needsUpdate(let version) = model.phase {
                if model.canUpdateHerdr {
                    Text("herdr on this host is \(version.description); Purrdr needs \(HerdrVersion.minimumSupported.description) or newer. Purrdr will update it, signed in as \(model.username)@\(model.address).")
                } else {
                    Text("This host has herdr \(version.description). Purrdr needs \(HerdrVersion.minimumSupported.description) or later. Update herdr on the host, then test the connection again.")
                }
            }
        }
    }

    @ViewBuilder
    private var relaySection: some View {
        Section {
            HStack {
                Text("This host connects through Relay Mode.")
                    .accessibilityIdentifier("hostEditor.relay.current")
                Spacer()
                HelpInfoButton(topic: .relayMonitoring)
            }
        }
    }

    // MARK: - 連線方式(#250)

    /// 三列攤開單選(#313、#622:系統 `.inline` Picker,同「設定」app 的勾選列),各附一句說明;選了才出現下面的連線欄位。
    private var connectionMethodSection: some View {
        Section {
            Picker("Connection", selection: $model.connectionMethod) {
                ForEach(model.selectableMethods, id: \.self) { method in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: method.title)
                        Text(method.summary)
                            .font(.subheadline)
                            .foregroundStyle(.palette(.inkSecondary))
                    }
                    .tag(Optional(method))
                    .accessibilityIdentifier("hostEditor.method.\(method.rawValue)")
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("Connection")
                .foregroundStyle(.palette(.inkSecondary))
        }
    }

    /// 先前使用的連線方式(#1208 C):進階資訊,預設收起;點開才看。選回那一種時位址與帳號已預填,只需確認並測試連線。
    private var previousConnectionSection: some View {
        Section {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Previously used: \(model.previousConnectionMethods.map(\.title).joined(separator: ", "))")
                    Text("Pick one above. Its details are filled in. Tap Test Connection to use it.")
                        .foregroundStyle(.palette(.inkSecondary))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("hostEditor.previousConnection.detail")
            } label: {
                Text("Before Relay Mode")
            }
            .accessibilityIdentifier("hostEditor.previousConnection")
        }
    }

    /// 位址、Port,SSH 另有帳號。
    private func connectionSection(_ method: HostConfiguration.ConnectionMethod) -> some View {
        Section {
            if method == .https, model.showsPairingRoute {
                Picker("How to Connect", selection: $model.pairingRoute) {
                    Text("Use Tailscale").tag(HostPairingRoute.tailscale)
                    Text("Your Domain or IP").tag(HostPairingRoute.ownAddress)
                }
                .pickerStyle(.inline)
                .accessibilityIdentifier("pairingRoute")
            }
            field(
                "Address", text: $model.address, prompt: method.usesHostService ? "my-mac.tailnet.ts.net" : "my-mac or 100.64.0.1",
                identifier: "address", focus: .address)
            .addressKeyboard()
            field("Port", text: $model.port, prompt: method.usesHostService ? "443" : "22", identifier: "port", focus: .port)
                .numberKeyboard()
            if model.connectionFields.contains(.username) {
                field("Account Name", text: $model.username, prompt: "Your account on that host", identifier: "username", focus: .username)
                    .usernameContent()
            }
        } header: {
            Text("Connection Details")
                .foregroundStyle(.palette(.inkSecondary))
        } footer: { // help:exempt (c) 主機上的步驟與位址錯誤
            connectionFooter(method)
                .foregroundStyle(.palette(.inkSecondary))
        }
    }

    @ViewBuilder
    private func connectionFooter(_ method: HostConfiguration.ConnectionMethod) -> some View {
        switch method {
        case .tailscaleSSH:
            EmptyView()
        case .openSSH:
            sameNetworkNotice
        case .relay:
            HStack {
                Spacer()
                HelpInfoButton(topic: .relayMonitoring)
            }
        case .https:
            VStack(alignment: .leading, spacing: 8) {
                if model.addressNeedsHTTPS {
                    Text("The address needs to be https.")
                        .foregroundStyle(.palette(.destructive))
                        .accessibilityIdentifier("hostEditor.addressNeedsHTTPS")
                }
                sameNetworkNotice
                Text("On the host, install the Purrdr host service, then do these steps.")
                if model.pairingInstructions.isEmpty {
                    Text("Enter the host’s address above to see the steps.")
                }
                ForEach(Array(model.pairingInstructions.enumerated()), id: \.offset) { _, step in
                    InstructionView(instruction: step)
                }
                Link("How to Install the Host Service", destination: PurrdrLinks.hostServiceGuide)
                    .foregroundStyle(.palette(.accentText))
                    .accessibilityIdentifier("hostEditor.hostServiceGuide")
            }
        }
    }

    @ViewBuilder
    private var sameNetworkNotice: some View {
        if model.worksOnSameNetworkOnly { SameNetworkNotice() }
    }

    /// 配對碼，右邊是掃描 QR code 的按鈕(裝置不支援時只能手動輸入)。
    private var pairingSection: some View {
        Section {
            HStack(spacing: 8) {
                field(
                    "Pairing Code", text: $model.pairingCode, prompt: model.needsPairingCode ? "K7QM-2XPA" : "Unchanged",
                    identifier: "pairingCode", focus: .pairingCode, uppercase: true)
                // 欄位也顯示成大寫：硬體鍵盤與貼上不受全大寫鍵盤影響。另一個交易才改，TextField 才會跟著更新。
                .onChange(of: model.pairingCode) { _, code in
                    let uppercased = code.uppercased()
                    if uppercased != code { model.pairingCode = uppercased }
                }
                if scanSource.isAvailable {
                    Button {
                        scanning = true
                    } label: {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.title2)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)  // listAction:exempt 純圖示的輔助鈕(列尾掃描 QR code),沿用系統 borderless 的 tint
                    .accessibilityLabel("Scan QR Code")
                    .accessibilityIdentifier("hostEditor.scanPairingCode")
                }
            }
        } header: {
            Text("Pairing")
                .foregroundStyle(.palette(.inkSecondary))
        }
    }

    /// herdr 路徑與 Session 收在「詳細資訊」(與主機指紋同一組)(HTTPS 的 herdr session 由主機服務決定)。
    private var advancedSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showsAdvanced) {
                if let fingerprint = model.hostKeyFingerprint {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Host Key")
                            .font(.subheadline.weight(.semibold))
                        Text(fingerprint.description)
                            .font(.purrdr(.identifier))
                            .textSelection(.enabled)
                            .accessibilityIdentifier("hostEditor.fingerprint")
                        InstructionView(
                            instruction: AddHostGuideInstruction(
                                text: String(localized: "To compare, run this on that host:"),
                                command: HostKeyFingerprint.compareCommand(on: model.hostOperatingSystem)))
                    }
                }
                field("herdr Path", text: $model.herdrPath, prompt: "herdr", identifier: "herdrPath", focus: .herdrPath)
                field("Session", text: $model.herdrSession, prompt: "Default", identifier: "herdrSession", focus: .herdrSession)
            } label: {
                Text("Details")
            }
            .accessibilityIdentifier("hostEditor.advanced")
        }
    }

    // MARK: - OpenSSH 登入

    @ViewBuilder
    private var signInSection: some View {
        Section {
            Picker("Sign In With", selection: $model.authentication) {
                Text("This Device’s Key").tag(HostConfiguration.OpenSSHAuthentication.deviceKey)
                Text("Imported Key").tag(HostConfiguration.OpenSSHAuthentication.importedKey)
                Text("Password").tag(HostConfiguration.OpenSSHAuthentication.password)
            }
            // 選項攤開成勾選列(#313,原型 agent-observer 第 2 版 A)。
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("hostEditor.signIn")
            switch model.authentication {
            case .deviceKey: deviceKeyRows
            case .importedKey: importedKeyRows
            case .password:
                LabeledContent("Password") {
                    SecureField("Password", text: $model.password, prompt: Text(model.hasStoredSecret ? "Unchanged" : "Required"))
                        .inputFieldTint()
                        .multilineTextAlignment(.leading)
                        .existingPasswordContent()
                        .focusOrder(.password, focus: $focus, next: nextField(after: .password))
                        .accessibilityIdentifier("hostEditor.password")
                }
                .id(HostEditorModel.InputField.password)
            }
        } header: {
            Text("Sign In")
                .foregroundStyle(.palette(.inkSecondary))
        }
    }

    @ViewBuilder
    private var deviceKeyRows: some View {
        if let publicKey = model.devicePublicKey {
            // 金鑰三步在同一頁(#346):打開終端機、貼上指令、回來測試連線。
            ForEach(Array(model.deviceKeySteps.enumerated()), id: \.offset) { index, step in
                NumberedStep(number: index + 1) {
                    InstructionView(instruction: step)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("hostEditor.keyStep.\(index + 1)")
            }
            NavigationLink {
                DevicePublicKeyView(publicKey: publicKey, username: model.username)
            } label: {
                LabeledContent {
                    Text(verbatim: publicKey.fingerprint.description)
                        .font(.purrdr(.identifier))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } label: {
                    Text("Public Key")
                }
            }
            .accessibilityIdentifier("hostEditor.devicePublicKey")
        } else if let problem = model.deviceKeyProblem {
            ErrorLabel(problem.text, area: "HostEditorView", error: problem.descriptor)
        } else {
            RowsSkeleton(count: 1, identifier: "hostEditor.devicePublicKey.loading")
                .task { await model.loadDeviceKey() }
        }
    }

    @ViewBuilder
    private var importedKeyRows: some View {
        if case .valid(let publicKey) = model.keyCheck {
            LabeledContent {
                Button("Replace") { model.privateKeyText = "" }
                    .listAction()
                    .accessibilityIdentifier("hostEditor.replaceKey")
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Private key, \(model.privateKeyText.split(whereSeparator: \.isNewline).count) lines")
                    Text(verbatim: publicKey.fingerprint.description)
                        .font(.purrdr(.identifier))
                        .foregroundStyle(.palette(.inkSecondary))
                        .textSelection(.enabled)
                }
            }
            .accessibilityIdentifier("hostEditor.importedKey")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Private Key")
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
                TextEditor(text: $model.privateKeyText)
                    .inputFieldTint()
                    .font(.purrdr(.command))
                    .frame(minHeight: 120)
                    .autocorrectionDisabled()
                    .plainTextInput()
                    // 多行輸入：return 是換行，收鍵盤靠「完成」或捲動。
                    .focused($focus, equals: .privateKey)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { privateKeyFrame = $0 }
                    .accessibilityLabel("Private Key")
                    .accessibilityIdentifier("hostEditor.privateKey")
            }
            .id(HostEditorModel.InputField.privateKey)
            .task(id: model.privateKeyText) {
                // 打字時不要每個字都檢查一次。
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                await model.checkKey()
            }
        }
        switch model.keyCheck {
        case .unchecked:
            HStack {
                ProgressView()
                Text("Checking key…")
            }
        case .invalid(let error):
            ErrorLabel(HostErrorText.keyImportMessage(error), area: "HostEditorView", error: error)
                .accessibilityIdentifier("hostEditor.keyProblem")
            if error == .rsaNotSupported || error.isUnsupportedKeyType {
                Button("Use This Device’s Key Instead") { model.useDeviceKeyInstead() }
                    .listAction()
                    .accessibilityIdentifier("hostEditor.useDeviceKey")
            }
        case .empty, .valid:
            EmptyView()
        }
    }

    /// 連線測試成功的結果列(SSH 與 HTTPS 共用)。
    private func connectedRow(_ title: Text, summary: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                title
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.palette(.accentText)) // iconColor:exempt 成功打勾
        }
        .accessibilityIdentifier("hostEditor.result")
    }

    private var testPagePresented: Binding<Bool> {
        Binding(get: { model.showsTestPage }, set: { if !$0 { model.leaveTestPage() } })
    }

    private func finishAdditionWhenConnected() {
        guard let addition, addition.httpsForm != nil, case .connected = model.phase, let host = addition.save() else { return }
        onSaved(host)
    }

    @ViewBuilder
    private var testStatus: some View {
        switch model.phase {
        case .testing where !model.showsTestPage:
            VStack(spacing: 12) {
                HStack {
                    ProgressView()
                    Text("Connecting to \(model.address)…")
                    Spacer()
                }
                ConnectionCancelButton(identifier: "hostEditor.connectingCancel") { model.cancelTest() }
            }
            .accessibilityElement(children: .contain)
        case .updating:
            HStack {
                ProgressView()
                Text("Updating herdr on \(model.address)…")
            }
        default:
            // 編輯主機的主要動作(存檔前要先測):填色底的大按鈕，一眼看得出能點(0.53 截圖：一般文字看不出是按鈕)。
            Button { Task { await model.test() } } label: {
                Text("Test Connection")
            }
                .primaryInlineButton()
                .frame(maxWidth: .infinity)
                .clearRow()
                .listRowInsets(EdgeInsets())
                .disabled(!model.canTest)
                .accessibilityIdentifier("hostEditor.test")
            switch model.phase {
            case .tested(let report):
                connectedRow(
                    report.herdrVersion.map { Text("Connected · herdr \($0.description) · \(report.operatingSystem.displayName)") }
                        ?? Text("Connected · \(report.missingHerdrText)"),
                    summary: report.summary)
            case .connected(let check):
                connectedRow(
                    check.herdrVersion.map { Text("Connected · herdr \($0)") } ?? Text("Connected · herdr isn’t ready yet"),
                    summary: check.summary)
            case .needsUpdate:
                if let update = model.herdrUpdate { HerdrRemoteUpdateContent(model: update) }
            case .failed(let message):
                ConnectionFailureView(
                    message: message, diagnosis: model.failureDiagnosis, details: model.failureDetails,
                    area: "HostEditorView", idPrefix: "hostEditor")
            case .restartServerRequired:
                // Windows 沒有 live handoff:更新只換了執行檔。
                Label {
                    Text("herdr is updated. Restart herdr on this host to use the new version, then test the connection again.")
                } icon: {
                    Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.palette(.statusNeedsYou))
                }
                .accessibilityIdentifier("hostEditor.result")
            default:
                EmptyView()
            }
        }
    }

    /// 單行欄位按 return 要移到的欄位;`nil` 收起鍵盤。
    private func nextField(after field: HostEditorModel.InputField) -> HostEditorModel.InputField? {
        model.inputField(after: field, showsAdvanced: showsAdvanced)
    }

    /// `uppercase`:全大寫鍵盤(配對碼)。要設在 TextField 上：外層再設會被這裡的 `.plainTextInput()` 蓋掉。
    private func field(
        _ label: LocalizedStringKey, text: Binding<String>, prompt: LocalizedStringKey, identifier: String,
        focus inputField: HostEditorModel.InputField, uppercase: Bool = false
    ) -> some View {
        LabeledContent(label) {
            // 輸入值靠左：靠右時尾端空白會被吃掉、看不見(#250)。
            let field = TextField(label, text: text, prompt: Text(prompt))
                .multilineTextAlignment(.leading)
                .inputFieldTint()
                .autocorrectionDisabled()
            Group {
                if uppercase {
                    field.uppercaseInput()
                } else {
                    field.plainTextInput()
                }
            }
            .focusOrder(inputField, focus: $focus, next: nextField(after: inputField))
            .accessibilityIdentifier("hostEditor.\(identifier)")
        }
        .id(inputField)
    }

    /// alert 用的 binding:關閉由按鈕自己處理(按鈕動作與關閉的先後順序不保證)。
    /// 主機能代為更新時,內容放在畫面裡(進度與指令放不進提示框)。
    private var presentingOutdated: Binding<Bool> {
        Binding(get: { model.phase.isOutdated && !model.explainsOutdatedInline }, set: { _ in })
    }

    private func presenting(_ keyPath: KeyPath<HostEditorModel.Phase, Bool>) -> Binding<Bool> {
        Binding(get: { model.phase[keyPath: keyPath] }, set: { _ in })
    }
}

extension HostEditorModel.Phase {
    var isConfirmingHostKey: Bool {
        if case .confirmHostKey = self { return true }
        return false
    }

    var isConfirmingTLSFingerprint: Bool {
        if case .confirmTLSFingerprint = self { return true }
        return false
    }

    var isHostKeyChanged: Bool {
        if case .hostKeyChanged = self { return true }
        return false
    }

    var isOutdated: Bool {
        if case .needsUpdate = self { return true }
        return false
    }

}

extension HostConfiguration.ConnectionMethod {
    /// 畫面上的名稱，不翻譯(OpenSSH 對一般使用者太技術，稱「SSH」,#477;內部值 `openSSH` 不變)。
    var title: String {
        switch self {
        case .tailscaleSSH: "Tailscale SSH"
        case .openSSH: "SSH"
        case .https: "HTTPS"
        case .relay: "Relay Mode"
        }
    }

    /// 卡片上的一句說明。
    var summary: LocalizedStringKey {
        switch self {
        case .tailscaleSSH: "Tailscale confirms who you are. No password or key needed."
        case .openSSH: "Sign in to the host with a password or key."
        case .https: "Pair with the Purrdr host service. Login Shell and Files aren’t available."
        case .relay: "Connect through Purrdr’s relay, with no Tailscale needed. Login Shell and Files aren’t available."
        }
    }
}

extension HostOperatingSystem {
    var displayName: String {
        switch self {
        case .macOS: "macOS"
        case .linux: "Linux"
        case .windows: "Windows"
        }
    }
}

extension HostProbeReport {
    /// 「herdr 0.9.5」:經 SSH 只看得到安裝的 herdr 版本;Agent 列表在主機服務裝好後才有。
    var summary: String { herdrVersion.map { "herdr \($0)" } ?? missingHerdrText }

    /// 找不到 herdr 時的說明;填了路徑的先請使用者檢查路徑。
    var missingHerdrText: String {
        usesCustomHerdrPath
            ? String(localized: "herdr wasn’t found. Check herdr Path, or clear it.")
            : String(localized: "herdr isn’t installed yet")
    }
}

extension HostEditorModel.HostServiceCheck {
    /// 「3 agents · Read-only」
    var summary: String {
        let agents = String(localized: "\(agentCount) agents")
        return readOnly == true ? agents + " · " + String(localized: "Read-only") : agents
    }
}

extension SSHKeyImportError {
    var isUnsupportedKeyType: Bool {
        if case .unsupportedKeyType = self { return true }
        return false
    }
}

private extension View {
    func addressKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.URL)
        #else
        self
        #endif
    }

    func numberKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// 配對碼是大寫字母(HIG TF-1);自動修正已由 `field` 關掉。
    func uppercaseInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.characters)
        #else
        self
        #endif
    }

    /// 主機上既有的密碼：不跳「建議強密碼」(#312)。
    func existingPasswordContent() -> some View {
        #if os(iOS)
        textContentType(.password)
        #else
        self
        #endif
    }

    /// 帳號欄標成使用者名稱，密碼自動填入才配得上對。
    func usernameContent() -> some View {
        #if os(iOS)
        textContentType(.username)
        #else
        self
        #endif
    }

    /// 單行欄位的焦點與 return:有下一個欄位就移過去(鍵上寫「下一個」),最後一個收起鍵盤(「完成」)。
    func focusOrder(
        _ field: HostEditorModel.InputField, focus: FocusState<HostEditorModel.InputField?>.Binding,
        next: HostEditorModel.InputField?
    ) -> some View {
        focused(focus, equals: field)
            .submitLabel(next == nil ? .done : .next)
            .onSubmit { focus.wrappedValue = next }
    }

    func plainTextInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}


/// 編輯器離開時的保護:push 的頁用 `discardChangesGuard`;sheet 用關閉鈕,有未存修改先問,也擋掉下滑關閉。
private struct EditorDismissal: ViewModifier {
    let isSheet: Bool
    let hasChanges: Bool
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSheet {
            content
                .interactiveDismissDisabled(hasChanges)
                .toolbar {
                    SheetCloseToolbar(identifier: "hostEditor.close") {
                        if hasChanges { confirming = true } else { dismiss() }
                    }
                }
                // confirmationDialog:anchor 由關閉鈕觸發,關閉鈕在工具列,對話框掛在 sheet 內容上
                .confirmationDialog("Discard your changes to this connection?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Discard Changes", role: .destructive) { dismiss() }
                    Button("Keep Editing", role: .cancel) {}
                }
        } else {
            content.discardChangesGuard(hasChanges: hasChanges, title: "Discard your changes to this host?")
        }
    }
}

extension HostEditorView where Bottom == EmptyView {
    init(
        model: HostEditorModel, showsIdentity: Bool = true, isSheet: Bool = false,
        addition: ConnectionAddition? = nil, onCancelAddition: (() -> Void)? = nil,
        onSaved: @escaping (HostConfiguration) -> Void, onIconSaved: @escaping () -> Void
    ) {
        self.init(
            model: model, showsIdentity: showsIdentity, isSheet: isSheet, addition: addition,
            onCancelAddition: onCancelAddition, onSaved: onSaved, onIconSaved: onIconSaved, bottomSection: { EmptyView() })
    }
}
