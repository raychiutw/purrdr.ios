import AuthenticationServices
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 帳號頁的內容(#246、#852):設定 tab 堆疊裡的一頁,沒有自己的 NavigationStack 與關閉鈕。
///
/// 只有已登入版(`AccountView`);登入、加入是 sheet(`SignInSheet`,#1263)。
/// 聊天與終端機不需要會員或訂閱，這個畫面不會擋在任何功能前面。
public struct MemberContent: View {
    @Bindable var model: MemberModel
    let plus: SubscriptionModel?
    let pushes: [HostPush]
    let pushDevices: PushDevicesModel?
    let hosts: HostsModel?
    /// 主機同步(帳號功能,#853):帳號頁的一區;Plus 關閉的版本是 `nil`。
    let hostSync: HostSyncModel?
    /// Purrdr Plus 頁開著:提示由那一頁自己顯示,帳號頁不重複。
    let isPlusOpen: Bool
    let openPlus: () -> Void
    /// 沒登入時(登出後的瞬間)帳號頁沒有內容,只給登入 sheet 的入口(#1263)。
    let signIn: () -> Void

    init(
        model: MemberModel, plus: SubscriptionModel? = nil, pushes: [HostPush] = [], pushDevices: PushDevicesModel? = nil,
        hosts: HostsModel? = nil, hostSync: HostSyncModel? = nil, isPlusOpen: Bool = false, openPlus: @escaping () -> Void = {},
        signIn: @escaping () -> Void = {}
    ) {
        self.hostSync = hostSync
        self.model = model
        self.plus = plus
        self.pushes = pushes
        self.pushDevices = pushDevices
        self.hosts = hosts
        self.isPlusOpen = isPlusOpen
        self.openPlus = openPlus
        self.signIn = signIn
    }

    public var body: some View {
        content
            // 根頁永遠是「Account」(推入的登入、加入頁自己有標題,系統返回鈕寫「Account」)。
            .navigationTitle("Account")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        .task {
            if model.phase == .unknown { await model.restore() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.phase == .signedOut {
            // 登入、加入是 sheet(#1263);帳號頁只有已登入版,這裡只是登出後路徑被收掉前的一瞬間。
            ContentUnavailableView {
                Label("Sign In or Join", systemImage: "person.crop.circle")
            } actions: {
                Button("Sign In", action: signIn) // listAction:exempt ContentUnavailableView 的 actions 由系統樣式畫
            }
            .emptyStateLabels()
            .scrollableEmptyState()
        } else if model.phase == .unknown {
            if model.isWorking {
                // 後台還沒回應、沒有上次的會員資料:帳號頁骨架(#496)。
                AccountSkeletonView()
            } else {
                // 連不上後台:說明加上設定區(設定不被後台狀態擋住)。
                List {
                    Group {
                        Section {
                            ContentUnavailableView {
                                Label("Can’t Reach Purrdr", systemImage: "wifi.exclamationmark")
                            } description: {
                                Text("Your sign-in is kept on this device. Try again when you’re online.")
                            } actions: {
                                Button("Try Again") { Task { await model.restore() } } // listAction:exempt ContentUnavailableView 的 actions 由系統樣式畫
                            }
                            .emptyStateLabels()
                            .clearRow()
                        }
                    }
                    .listRow()
                }
                .appGroupedList()
                .pullToReload { await model.restore() }
            }
        } else {
            AccountView(
                model: model, plus: plus, pushes: pushes, pushDevices: pushDevices, hosts: hosts, hostSync: hostSync,
                isPlusOpen: isPlusOpen, openPlus: openPlus)
        }
    }

    private var signedInMember: Member? {
        if case .signedIn(let member) = model.phase { return member }
        return nil
    }
}

/// 登入／加入的單一 sheet(#1263、ADR-0030):設定各入口與付費牆的「登入以訂閱」共用。
/// 先選登入或加入,加入的步驟(開通 Plus、通知、完成)都在 sheet 自己的堆疊裡;走完自動關閉,回到開啟它的那一頁。
struct SignInSheet: View {
    let model: MemberModel
    var plus: SubscriptionModel?
    @State private var entry = AccountEntryFlow()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AccountEntryStack(
            model: model, entry: $entry, plus: plus, onClose: { dismiss() }
        ) {
            ChoosePage(value: { $0 })
                .navigationTitle("Account")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { SheetCloseToolbar(identifier: "member.signIn.cancel") }
        }
        .onChange(of: isFinished) { _, finished in
            if finished { dismiss() }
        }
    }

    /// (onChange 只看變化:已登入時才開的 sheet 初始值就是 true、不會自動關;目前入口都是沒登入才開。)
    /// 已登入且流程走完(登入完成、加入的完成頁離開);加入中途(開通 Plus、通知)留在 sheet。
    private var isFinished: Bool {
        model.phase.isSignedIn && entry.shownScreen(phase: model.phase, hasPlus: plus != nil) == nil
    }
}

// MARK: - 登入

/// Sign in with Apple 與 Google 按鈕：同寬、同高、同圓角(Apple 按鈕不得小於其他登入按鈕)。
struct SignInButtons: View {
    let model: MemberModel
    let linking: Bool
    let methods: [SignInMethod]
    /// 登入頁「登入」、加入頁「註冊」的按鈕說法(連結另一種方式時是「繼續」)。
    var copy: AccountEntryFlow.SignInCopy = .signIn

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.usesTestingSignIn) private var usesTestingSignIn
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    /// 跟著字級放大，但最高 88 pt,免得 AX 字級時把說明擠出畫面。
    @ScaledMetric(relativeTo: .body) private var scaledHeight: CGFloat = 50
    private var height: CGFloat { min(max(scaledHeight, 50), 88) }
    static let cornerRadius: CGFloat = 25

    var body: some View {
        VStack(spacing: 12) {
            ForEach(methods, id: \.self) { method in
                if usesTestingSignIn {
                    testingButton(method)
                } else {
                    switch method {
                    case .apple: appleButton
                    case .google: googleButton
                    }
                }
            }
        }
        .disabled(model.isWorking)
    }

    private var googleTitle: LocalizedStringKey {
        if linking { return "Continue with Google" }
        return copy == .signUp ? "Sign Up with Google" : "Sign in with Google"
    }

    /// UI 測試:不開系統登入,直接以固定憑證登入假後台(註冊頁的憑證讓假後台新建會員,登入頁的是既有會員)。
    private func testingButton(_ method: SignInMethod) -> some View {
        Button {
            let credential = SignInCredential(
                method: method, idToken: copy == .signUp ? "ui-testing-new" : "ui-testing-existing", nonce: "ui-testing",
                authorizationCode: method == .apple ? "ui-testing" : nil)
            Task {
                if linking { await model.link(with: credential) } else { await model.signIn(with: credential, joining: copy == .signUp) }
            }
        } label: {
            Text(method == .apple ? (copy == .signUp ? "Sign up with Apple" : "Sign in with Apple") : googleTitle)
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .foregroundStyle(.palette(.ink))
                .surfaceMark(.base, in: Capsule())
                .overlay(Capsule().strokeBorder(.palette(.inkSecondary), lineWidth: 1))
                .contentShape(Capsule())
        }
        .accessibilityIdentifier(method == .apple ? "member.signIn.apple" : "member.signIn.google")
    }

    private var appleButton: some View {
        SignInWithAppleButton(linking ? .continue : (copy == .signUp ? .signUp : .signIn)) { request in
            request.requestedScopes = [.email]
            request.nonce = model.beginAppleAuthorization(linking: linking, joining: copy == .signUp)
        } onCompletion: { result in
            switch result {
            case .success(let authorization):
                guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                      let idToken = credential.identityToken.map({ String(decoding: $0, as: UTF8.self) }),
                      let code = credential.authorizationCode.map({ String(decoding: $0, as: UTF8.self) }) else {
                    model.appleAuthorizationFailed(canceled: false)
                    return
                }
                Task { await model.completeAppleAuthorization(idToken: idToken, authorizationCode: code) }
            case .failure(let error):
                model.appleAuthorizationFailed(canceled: (error as? ASAuthorizationError)?.code == .canceled)
            }
        }
        // 淺色背景用 black,深色背景用 white(HIG:black 不可放在深色背景)。
        .signInWithAppleButtonStyle(colorScheme == .dark ? SignInWithAppleButton.Style.white : SignInWithAppleButton.Style.black)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .clipShape(Capsule())
        .accessibilityIdentifier("member.signIn.apple")
    }

    private var googleButton: some View {
        Button {
            Task {
                let browser: GoogleSignIn.Browser = { url, scheme in
                    do {
                        return try await webAuthenticationSession.authenticate(
                            using: url,
                            callback: .customScheme(scheme),
                            preferredBrowserSession: .ephemeral,
                            additionalHeaderFields: [:]
                        )
                    } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                        throw GoogleSignInError.canceled
                    }
                }
                if linking {
                    await model.linkGoogle(browser: browser)
                } else {
                    await model.signInWithGoogle(browser: browser, joining: copy == .signUp)
                }
            }
        } label: {
            Text(googleTitle)
                .font(.body.weight(.medium))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .foregroundStyle(.palette(.ink))
                .surfaceMark(.base, in: Capsule())
                .overlay(Capsule().strokeBorder(.palette(.inkSecondary), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressableCard(cornerRadius: Self.cornerRadius))
        .accessibilityIdentifier("member.signIn.google")
    }
}

// MARK: - 帳號頁

/// 帳號頁(#409、設計稿第 27 組):會員資訊、Purrdr Plus 卡(各狀態)、Plus 功能(沒有 Plus 時鎖定但列仍可點並說明)、
/// 通知裝置、登入方式、登入中的裝置、登出、刪除會員。
struct AccountView: View {
    let model: MemberModel
    let plus: SubscriptionModel?
    let pushes: [HostPush]
    let pushDevices: PushDevicesModel?
    let hosts: HostsModel?
    let hostSync: HostSyncModel?
    let isPlusOpen: Bool
    let openPlus: () -> Void
    @State private var confirmingDeletion = false
    @State private var confirmingSignOut = false
    /// 刪除會員前先處理訂閱的頁面(#412):有仍會扣款的訂閱才出現。
    @State private var deletionSubscription: DeletionSubscriptionNotice?
    @State private var showingDeletionSubscription = false
    /// 在訂閱說明頁選了「繼續刪除會員」:等頁面退回帳號頁後才跳確認(同時退頁與跳 alert 會被 SwiftUI 吞掉)。
    @State private var continuedDeletion = false
    @State private var managingSubscription = false

    private var signedInMember: Member? {
        if case .signedIn(let member) = model.phase { return member }
        return nil
    }

    private var notifyingHostNames: [String] { pushes.notifyingHostNames }

    var body: some View {
        list
    }

    private var list: some View {
        List {
            Group {
                Section {
                    AccountHeader(member: signedInMember)
                }

                if let plus, !isPlusOpen {
                    SubscriptionNoticeSection(plus: plus)
                }

                if model.isConnectionLimited {
                    // 後台暫時連不上(#406):登入仍然有效,不是被登出。
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Can’t reach Purrdr for now. You’re still signed in.", systemImage: "wifi.exclamationmark")
                                .foregroundStyle(.palette(.inkSecondary))
                                .keepsIconColor()
                            Button("Try Again") { Task { await model.restore() } }
                                .listAction()
                                .accessibilityIdentifier("account.connectionLimited.retry")
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("account.connectionLimited")
                    }
                }

                if let plus {
                    if let subscription = plus.subscription, subscription.pendingReview {
                        Section {
                            ErrorLabel(String(localized: "Your two old members were combined. Another subscription (\(subscription.store.displayName)) needs your attention: cancel it there to avoid paying twice."), area: "MemberView",
                                       error: ErrorDescriptor(category: "Subscription", code: "pendingReview"))
                            .accessibilityIdentifier("account.pendingReview")
                        }
                    }
                    plusSection(plus: plus)
                }
                if signedInMember != nil, let pushDevices {
                    // 訂閱到期也顯示：仍可遠端關閉遺失的裝置。
                    Section {
                        NavigationLink(value: SettingsRoute.pushDevices) {
                            LabeledContent("Notification Devices") {
                                if pushDevices.hasLoaded { Text("\(pushDevices.devices.count) devices") }
                            }
                        }
                        .accessibilityIdentifier("member.pushDevices")
                        // 今日推播上限是帳號層級的數字,只在這裡顯示一次(ADR-0028)。
                        if let usage = hosts?.pushUsage?.usage { PushUsageRow(usage: usage) }
                    } header: {
                        Text("Notifications")
                            .foregroundStyle(.palette(.inkSecondary))
                    }
                }

                if signedInMember != nil, let plus, let hostSync {
                    hostSyncSection(plus: plus, hostSync: hostSync)
                }

                if let member = signedInMember {
                    Section {
                        NavigationLink(value: SettingsRoute.signInAndDevices) {
                            LabeledContent("Sign-In and Devices") {
                                Text(verbatim: member.identities.map(\.method.shortName).formatted(.list(type: .and)))
                            }
                        }
                        .accessibilityIdentifier("member.signInAndDevices")
                    }
                    Section {
                        Button("Sign Out", role: .destructive) { confirmingSignOut = true }
                            .destructiveListAction()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .accessibilityIdentifier("member.signOut")
                            // 確認對話框掛在觸發的按鈕上,錨定在按鈕(#625)。
                            .confirmationDialog("Sign Out?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                                Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { Task { await model.signOut() } }
                                    .accessibilityIdentifier("member.signOut.confirm")
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                if plus == nil {
                                    Text("Signing out turns off notifications for this device. Hosts and chats keep working — they don’t need a member account.")
                                } else {
                                    Text("Signing out turns off notifications for this device and pauses host sync. Hosts and chats keep working — they don’t need a member account.")
                                }
                            }
                    }
                    Section {
                        Button("Delete Member", role: .destructive) { startDeletion() }
                            .destructiveListAction()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .accessibilityIdentifier("member.delete")
                    }
                }
            }
            .listRow()
        }
        .appGroupedList()
        .accessibilityIdentifier("sheet.account")
        .disabled(model.isWorking)
        .task(id: signedInMember?.id) { await loadAccountPage() }
        .pullToReload { await loadAccountPage() }
        .manageSubscriptions(isPresented: $managingSubscription)
        .pushDevicesLoading(signedInMember != nil ? pushDevices : nil, notifyingHostNames: notifyingHostNames)
        .alert(plus?.notice?.title ?? "", isPresented: subscriptionNoticePresented, presenting: plus?.notice) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
        .reportsErrorDisplay(plus?.notice?.displayedError, area: "MemberView")
        .navigationDestination(isPresented: $showingDeletionSubscription) {
            if let deletionSubscription {
                DeletionSubscriptionView(
                    notice: deletionSubscription,
                    manage: { managingSubscription = true },
                    proceed: {
                        continuedDeletion = true
                        showingDeletionSubscription = false
                    })
            }
        }
        .onChange(of: showingDeletionSubscription) { _, showing in
            guard !showing, continuedDeletion else { return }
            continuedDeletion = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                confirmingDeletion = true
            }
        }
        .alert("Delete Member?", isPresented: $confirmingDeletion) {
            Button("Delete Member", systemImage: "trash", role: .destructive) { Task { await model.deleteMember() } }
                .accessibilityIdentifier("member.delete.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            if model.canVerifyOwner {
                Text("Your member account, synced hosts, and notifications on all your devices will be deleted from the server. This can’t be undone.")
            } else {
                Text("Your member account, synced hosts, and notifications on all your devices will be deleted from the server. This can’t be undone. This device has no passcode, so Purrdr can’t verify it’s you; confirming here is enough.")
            }
        }
    }

    /// 刪除會員:有仍會扣款的訂閱先處理訂閱(Apple／Google 會繼續收費),沒有才直接問刪除確認(#412)。
    /// 進頁與下拉重新整理讀同一組資料(#1070);
    private func loadAccountPage() async {
        await plus?.refresh()
        await model.signInDevices.load()
        await hosts?.pushUsage?.load()
    }

    private func startDeletion() {
        if let notice = DeletionSubscriptionNotice(subscription: plus?.subscription) {
            deletionSubscription = notice
            showingDeletionSubscription = true
        } else {
            confirmingDeletion = true
        }
    }

    /// Purrdr Plus 頁開著時它自己顯示提示,帳號頁不重複顯示。
    private var subscriptionNoticePresented: Binding<Bool> {
        Binding(
            get: { (plus?.notice.map { !$0.isInformational } ?? false) && !isPlusOpen },
            set: { if !$0 { plus?.notice = nil } })
    }

    /// 主機同步(#853,從每台主機頁搬來):開關與狀態;沒有 Purrdr Plus 時說明並推入 Plus 頁。
    private func hostSyncSection(plus: SubscriptionModel, hostSync: HostSyncModel) -> some View {
        Section {
            if AccountState(authentication: .signedIn, plus: plus.plusStatus).hasPlus {
                HostSyncRows(model: hostSync)
            } else {
                NavigationLink(value: SettingsRoute.plus) {
                    HostRowLabel(title: "Sync Hosts", subtitle: "Needs Purrdr Plus")
                }
                .accessibilityIdentifier("account.hostSync.plus")
            }
        } header: {
            HStack {
                Text("Host Sync")
                    .foregroundStyle(.palette(.inkSecondary))
                Spacer()
                HelpInfoButton(topic: .hostSync)
            }
        }
    }

    private func plusSection(plus: SubscriptionModel) -> some View {
        Section {
            PlusCardView(
                card: plus.plusCard, subscription: plus.subscription, isWorking: plus.isWorking || model.isWorking,
                perform: { perform($0, plus: plus) }, manage: { managingSubscription = true })
        } header: {
            Text("Purrdr Plus")
                .foregroundStyle(.palette(.inkSecondary))
        }
    }

    private func perform(_ button: PlusCard.Button, plus: SubscriptionModel) {
        switch button {
        case .activatePlus, .renew: openPlus()
        case .restorePurchases: Task { await plus.restore() }
        case .transferSubscription: Task { await plus.transferSubscription() }
        case .updatePaymentMethod: managingSubscription = true
        case .retry: Task { await plus.refresh() }
        }
    }
}

extension MemberSubscription.Store {
    var displayName: String {
        switch self {
        case .appStore: String(localized: "App Store")
        case .googlePlay: String(localized: "Google Play")
        }
    }
}

/// 登入與裝置頁(#409、#410、#1266):登入方式(新增、移除、合併)與登入中的裝置(可撤銷其他裝置)併成一頁。
struct SignInAndDevicesView: View {
    @Bindable var model: MemberModel
    let member: Member

    var body: some View {
        List {
            Group {
                SignInMethodsSections(model: model, member: member)
                SignInDevicesSections(model: model.signInDevices)
            }
            .listRow()
        }
        .appGroupedList()
        .pullToReload { await model.signInDevices.load() }
        .disabled(model.isWorking)
        .accessibilityIdentifier("account.signInAndDevices")
        .navigationTitle("Sign-In and Devices")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.signInDevices.load() }
        .sheet(isPresented: Binding(get: { model.pendingMerge != nil }, set: { if !$0 { model.cancelMerge() } })) {
            if let proposal = model.pendingMerge {
                MergeConfirmView(model: model, summary: proposal.summary)
                    .interruptionTask()
            }
        }
    }
}

/// 登入中的裝置區段:每支裝置一列,可撤銷其他裝置(= 把它登出,要先確認是本人)。
private struct SignInDevicesSections: View {
    @Bindable var model: SignInDevicesModel

    var body: some View {
        Group {
            if let problem = model.problem {
                Section {
                    ErrorLabel(problem.text, area: "MemberView", error: problem.descriptor)
                        .accessibilityIdentifier("account.signInDevices.problem")
                    Button("Try Again") { Task { await model.load() } }
                        .listAction()
                }
            }
            Section {
                if let devices = model.devices {
                    ForEach(devices) { device in
                        SignInDeviceRow(
                            device: device, isBusy: model.busyDeviceIDs.contains(device.id),
                            isConfirming: Binding(
                                get: { model.pendingRevoke?.id == device.id },
                                set: { if !$0, model.pendingRevoke?.id == device.id { model.pendingRevoke = nil } }),
                            confirm: { Task { await model.revoke(device) } }
                        ) {
                            model.pendingRevoke = device
                        }
                    }
                } else if model.problem == nil {
                    // 整頁第一次載入:骨架(#626)。
                    RowsSkeleton(identifier: "account.signInDevices.loading")
                }
            } header: {
                Text("Signed-In Devices")
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
    }
}

private struct SignInDeviceRow: View {
    let device: SignInDevice
    let isBusy: Bool
    /// 登出確認對話框掛在這一列上,錨定在觸發的列(#625)。
    @Binding var isConfirming: Bool
    let confirm: () -> Void
    let signOut: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: device.model == "iPad" ? "ipad" : "iphone")
                .frame(width: 28)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.displayName)
                let model = device.name == nil ? nil : device.model
                Group {
                    if device.isCurrent {
                        if let model { Text("This device · \(model)") } else { Text("This device") }
                    } else if let model {
                        Text("Last active \(device.lastActiveAt.formatted(.relative(presentation: .named))) · \(model)")
                    } else {
                        Text("Last active \(device.lastActiveAt.formatted(.relative(presentation: .named)))")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if !device.isCurrent {
                Button("Sign Out", role: .destructive, action: signOut)
                    .destructiveListAction()
                    .disabled(isBusy)
                    .accessibilityIdentifier("account.signInDevice.signOut.\(device.id)")
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account.signInDevice.\(device.id)")
        // confirmationDialog:anchor 登出由列的滑動或長按選單觸發,對話框錨定在那一列
        .confirmationDialog(
            Text("Sign out \(device.displayName)?"), isPresented: $isConfirming, titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive, action: confirm)
                .accessibilityIdentifier("account.signInDevices.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This device will have to sign in again.")
        }
        // 左滑與長按選單與列上的「Sign Out」同一個動作(#626);目前這支不能登出。不用 destructive role:登出要先確認。
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !device.isCurrent, !isBusy {
                Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", action: signOut)
                    .redSwipeAction()
                    .accessibilityIdentifier("account.signInDevice.swipeSignOut.\(device.id)")
            }
        }
        .contextMenu {
            if !device.isCurrent, !isBusy {
                Button("Sign Out…", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive, action: signOut)
            }
        }
    }
}

extension SignInDevice {
    var displayName: String {
        name ?? model ?? String(localized: "Unnamed Device")
    }
}

/// 帳號頁頂端一列(設計稿第 27 組):小頭像、email 與登入方式摘要;未加入會員顯示人頭圖。
private struct AccountHeader: View {
    let member: Member?

    var body: some View {
        HStack(spacing: 12) {
            AccountAvatar(member: member)
                .font(.title3)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if let member {
                        if let name = member.accountName {
                            Text(verbatim: name)
                        } else {
                            Text("Purrdr Member")
                        }
                    } else {
                        Text("Not a Member Yet")
                    }
                }
                .fontWeight(.semibold)
                if let member, !member.identities.isEmpty {
                    Text(verbatim: member.identities.map(\.method.shortName).formatted(.list(type: .and)))
                        .font(.subheadline)
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 帳號頭像：主色(`accent`)圓底上的頭像字;沒有字時用人像符號，未加入會員(`nil`)用系統人頭圖。帳號鈕與帳號頁共用。
struct AccountAvatar: View {
    let member: Member?

    var body: some View {
        Group {
            if let member {
                ZStack {
                    Circle().fill(.palette(.accent))
                    Group {
                        if let initial = member.avatarInitial {
                            Text(verbatim: initial)
                        } else {
                            Image(systemName: "person.fill")
                        }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(.palette(.onAccent))
                }
            } else {
                // 沒登入:系統人頭圖(圖示而非文字，AX 字級時帳號鈕收進溢出選單，選單項目不會把畫面上的符號當名稱)。
                Image(systemName: "person.crop.circle")
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.light)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
        .accessibilityHidden(true)
    }
}

/// 登入方式區段(#410、設計稿第 28 組):已綁定的方式與移除(至少保留一種)、新增另一種;
/// 新增、移除、合併都要先確認身分。新增時發現已屬另一個會員,出合併確認頁(兩邊摘要)。
private struct SignInMethodsSections: View {
    @Bindable var model: MemberModel
    let member: Member
    @State private var removing: SignInMethod?

    var body: some View {
        Group {
            Section {
                ForEach(member.identities, id: \.method) { identity in
                    LabeledContent {
                        if member.identities.count > 1 {
                            Button("Remove", role: .destructive) { removing = identity.method }
                                .destructiveListAction()
                                .accessibilityLabel(Text("Remove \(identity.method.displayName)"))
                                .accessibilityIdentifier("member.identity.remove.\(identity.method.rawValue)")
                        }
                    } label: {
                        Text(verbatim: identity.method.shortName)
                        if let email = identity.email {
                            Text(verbatim: email).foregroundStyle(.palette(.inkSecondary))
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("member.identity.\(identity.method.rawValue)")
                    // 確認對話框掛在各列上,錨定在觸發的列(#625)。
                    // confirmationDialog:anchor 移除由列的滑動或列尾按鈕觸發,對話框錨定在那一列
                    .confirmationDialog(
                        Text("Remove \(identity.method.displayName)?"),
                        isPresented: Binding(
                            get: { removing == identity.method },
                            set: { if !$0, removing == identity.method { removing = nil } }),
                        titleVisibility: .visible
                    ) {
                        Button("Remove", role: .destructive) { Task { await model.unlink(identity.method) } }
                            .accessibilityIdentifier("member.identity.remove.confirm")
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("You won’t be able to sign in with \(identity.method.displayName) anymore. You’ll confirm it’s you next.")
                    }
                    // 可移除的列一律有左滑(#626);至少保留一種,所以只剩一種時沒有。不用 destructive role:移除要先確認身分。
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if member.identities.count > 1 {
                            Button("Remove", systemImage: "trash") { removing = identity.method }
                                .redSwipeAction()
                                .accessibilityLabel(Text("Remove \(identity.method.displayName)"))
                                .accessibilityIdentifier("member.identity.swipeRemove.\(identity.method.rawValue)")
                        }
                    }
                }
            } header: {
                Text("Sign-In Methods")
                    .foregroundStyle(.palette(.inkSecondary))
            }

            let unlinked = SignInMethod.allCases.filter { member.identity($0) == nil }
            if !unlinked.isEmpty {
                Section {
                    SignInButtons(model: model, linking: true, methods: unlinked)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                } header: {
                    Text("Add Sign-In Method")
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
        }
    }
}

/// 合併確認頁(設計稿第 28 組「新增 Google 時發現已是會員」):兩邊的摘要,確認後才合併。
struct MergeConfirmView: View {
    let model: MemberModel
    let summary: MemberMergeSummary

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("This Account Is Already a Member")
                                .font(.title3.weight(.bold))
                                .accessibilityAddTraits(.isHeader)
                            Text("That sign-in method already belongs to another member. Combine the two members into one? Both methods will then sign in to the same member, and their hosts and notification devices are combined.")
                                .font(.subheadline)
                                .foregroundStyle(.palette(.inkSecondary))
                        }
                        .clearRow()
                    }
                    Section {
                        MergeSideRow(title: "This member", side: summary.current)
                            .accessibilityIdentifier("member.merge.current")
                        MergeSideRow(title: "The other member", side: summary.other)
                            .accessibilityIdentifier("member.merge.other")
                    } footer: { // help:exempt 不能合併的原因(停用原因)
                        if !summary.canMerge {
                            Text("Members that both have an active subscription can’t be combined. Cancel one of them first.")
                                .accessibilityIdentifier("member.merge.blocked")
                        }
                    }
                }
                .listRow()
            }
            .appGroupedList()
            .navigationTitle("Add Sign-In Method")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                SheetCloseToolbar(identifier: "member.merge.cancel") { model.cancelMerge() }
                ModalConfirmToolbar(
                    title: "Combine", identifier: "member.merge.confirm",
                    isEnabled: summary.canMerge && !model.isWorking
                ) { Task { await model.confirmMerge() } }
            }
            .accessibilityIdentifier("sheet.merge")
        }
    }
}

private struct MergeSideRow: View {
    let title: LocalizedStringKey
    let side: MemberMergeSummary.Side

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
            Text(verbatim: side.identities.map { identity in
                [identity.method.shortName, identity.email].compactMap { $0 }.joined(separator: " ")
            }.formatted(.list(type: .and)))
            Text(verbatim: details)
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts = [side.hasActiveSubscription ? String(localized: "Has Purrdr Plus") : String(localized: "No subscription")]
        if side.hostCount > 0 { parts.append(String(localized: "\(side.hostCount) hosts")) }
        return parts.joined(separator: " · ")
    }
}

extension SignInMethod {
    /// 帳號頁摘要用的短名稱(「Apple、Google」)。
    var shortName: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        }
    }

    var displayName: String {
        switch self {
        case .apple: String(localized: "Sign in with Apple")
        case .google: "Google"
        }
    }
}

extension MemberNotice {
    var title: LocalizedStringKey {
        switch self {
        case .failed: "Couldn’t Finish"
        case .subscriptionConflict: "Can’t Combine Members"
        case .subscriptionInUse: "Subscription Belongs to Another Member"
        case .methodAlreadyLinked: "Already Linked"
        case .merged: "Members Combined"
        case .autoLinked: "Signed In to Your Existing Member"
        case .deleted: "Member Deleted"
        case .signedOut: "Signed Out"
        case .signOutBackendUnreachable: "Can’t Reach Purrdr"
        }
    }

    var message: String {
        switch self {
        case .failed(let message):
            message
        case .subscriptionConflict:
            String(localized: "Both members have an active subscription, and a member can only have one. Cancel one of them first, then try again. Nothing was changed.")
        case .subscriptionInUse:
            String(localized: "That subscription already belongs to another member.")
        case .methodAlreadyLinked:
            String(localized: "This member already has that kind of sign-in method. Unlink it first.")
        case .merged:
            String(localized: "Both sign-in methods now sign in to the same member. Hosts and notification devices were combined.")
        case .autoLinked:
            String(localized: "This account uses the same verified email as an existing member, so it now signs in to that member.")
        case .deleted:
            String(localized: "Your member account and its data were deleted. If you subscribed to Purrdr Plus, cancel it in Settings › Apple Account › Subscriptions so you aren’t charged again.")
        case .signedOut:
            String(localized: "Your sign-in expired. Sign in again to continue.")
        case .signOutBackendUnreachable:
            String(localized: "Couldn’t notify Purrdr, so this device’s notification pairing may still be active. You can sign out anyway.")
        }
    }
}


// MARK: - 沒登入流程的外框(標題、左上動作、步驟)

extension AccountEntryFlow {
    /// 目前要顯示的沒登入流程畫面;`nil` 表示顯示帳號頁。
    ///
    /// 已登入時,剛登入完成、還在換頁的那一刻(登入頁、建立會員頁)照舊顯示,免得閃出帳號頁;
    /// 沒有 Purrdr Plus 的 model 時加入流程到建立會員為止。
    func shownScreen(phase: MemberModel.Phase, hasPlus: Bool) -> Screen? {
        switch (phase, screen) {
        case (.signedOut, .account): .choose
        case (.signedOut, let screen): screen
        case (.signedIn, .signIn): .signIn
        case (.signedIn, .join): hasPlus || join.step == .createMember ? .join : nil
        default: nil
        }
    }
}

/// 沒登入流程推入頁的 toolbar:左上交給系統返回鈕;加入第 2 步起不能回到已建立的會員,
/// 隱藏返回鈕、左上是「關閉」(之後在帳號頁繼續);右上加入流程的「n / 4」。
struct AccountEntryPageToolbar: ToolbarContent {
    let entry: AccountEntryFlow
    let page: AccountEntryFlow.Page
    let onClose: () -> Void

    var body: some ToolbarContent {
        if case .joinStep = page {
            // 所有 modal 的關閉都在左上角「X」(#613)。
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark", action: onClose)
                    .iconMonochrome()
                    .accessibilityLabel(Text("Close. Continue in Account Later"))
                    .accessibilityIdentifier("member.signIn.cancel")
            }
        }
        if let indicator = entry.stepIndicator {
            ToolbarItem(placement: .confirmationAction) {
                Text(verbatim: "\(indicator.current) / \(indicator.total)")
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityLabel(Text("Step \(indicator.current) of \(indicator.total)"))
                    .accessibilityIdentifier("member.entry.step")
            }
        }
    }
}

/// 刪除會員前先處理訂閱(#412、設計稿第 28 組、App Store 審查準則 5.1.1(v)):
/// 說明刪除不會取消訂閱、商店會繼續收費。App Store 訂閱提供系統的「管理訂閱」;Google Play 只給文字指引、不放連結。
struct DeletionSubscriptionView: View {
    let notice: DeletionSubscriptionNotice
    let manage: () -> Void
    let proceed: () -> Void

    var body: some View {
        List {
            Group {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Take Care of Your Subscription First")
                            .font(.title3.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(.palette(.inkSecondary))
                            .accessibilityIdentifier("member.deleteSubscription.message")
                    }
                    .clearRow()
                }
                if notice == .appStore {
                    Section {
                        Button("Manage Subscription", action: manage)
                            .listAction()
                            .accessibilityIdentifier("member.deleteSubscription.manage")
                    }
                }
                Section {
                    Button("Continue Deleting Member", role: .destructive, action: proceed)
                        .destructiveListAction()
                        .accessibilityIdentifier("member.deleteSubscription.continue")
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("Delete Member")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier("member.deleteSubscription")
    }

    private var message: String {
        switch notice {
        case .appStore:
            String(localized: "You have Purrdr Plus through the App Store. Deleting your member account doesn’t cancel it, and Apple will keep charging you. Cancel the subscription first, then continue.")
        case .googlePlay:
            String(localized: "You have Purrdr Plus through Google Play. Deleting your member account doesn’t cancel it, and Google will keep charging you. Go to Google Play to cancel it first, then continue.")
        }
    }
}
