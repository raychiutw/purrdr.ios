import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 聊天列表一列的內容(diffable 的 identifier 是列 id,內容變了才重畫那一列)。
enum ChatListRowContent: Equatable {
    case older(ConversationModel.Older)
    case away(AwaySummary, isCollapsed: Bool)
    case entry(ConversationRow, turnHeader: AgentTurnHeader?)
    case pending(PendingItem)
    case notice(DisplayedError)
    /// 「需要你」的列(#680):等待回答的卡片(`cardID`、`isAwaiting`)。
    /// 帶內容是為了卡片換了或結束時,diffable 與列高快取知道這一列要重畫、重量。
    case prompt(cardID: String?, isAwaiting: Bool, needsUpdate: Bool, sourceHint: String?)
    case working
}

extension ChatListRowContent {
    /// 這一列在 diffable data source 裡的 id(與 `ChatListRowPlan.ids` 的組法一致)。
    var rowID: String {
        switch self {
        case .older: ChatListRowPlan.olderID
        case .away: ChatListRowPlan.awayID
        case .entry(let row, _): row.id
        case .pending(let item): item.id
        case .notice: ChatListRowPlan.noticeID
        case .prompt: ChatListRowPlan.promptID
        case .working: ChatListRowPlan.workingID
        }
    }
}

extension ChatListRowContent {
    /// 同一種列的高度大致相近:沒量過的列用同種列的平均高度當估計(`ChatListHeightCache`)。
    var kind: String {
        switch self {
        case .older: "older"
        case .away: "away"
        case .entry: "entry"
        case .pending: "pending"
        case .notice: "notice"
        case .prompt: "prompt"
        case .working: "working"
        }
    }
}

/// 聊天列表由上而下的列與各列內容。
struct ChatListContent: Equatable {
    var ids: [String] = []
    var rows: [String: ChatListRowContent] = [:]
}

/// 讓畫面(「跳到最新」鈕、輸入列)呼叫列表;列表在 iOS 才有,其他平台只是空殼。
@MainActor
final class ChatListHandle {
    var jumpToLatestAction: (() -> Void)?
    var inputBarArrangedAction: (() -> Void)?
    var revealAction: ((String) -> Void)?
    /// 列表最近量到的可見高度(畫面在空狀態與列表之間切換時補報)。
    var visibleHeight: Double?

    func jumpToLatest() { jumpToLatestAction?() }
    func inputBarArranged() { inputBarArrangedAction?() }
    /// 捲到指定列(搜尋命中)。
    func reveal(rowID: String) { revealAction?(rowID) }
}

#if os(iOS)
import UIKit

/// 包進 SwiftUI 的聊天列表:`UICollectionView` + 自訂 layout + diffable data source,列內容用 `UIHostingConfiguration`(ADR-0014)。
/// 捲動完全由捲動決策者的指令驅動;畫面只提供資料與回呼。
/// 寫進列的 hosted view 的環境值(`ConversationView.rowView` 重新注入的那幾個會變的):變了就要讓已設定的 cell 重畫。
struct ChatListRowEnvironment: Equatable {
    var inlineSlashNames: Set<String>
}

struct ChatListView: UIViewControllerRepresentable {
    let content: ChatListContent
    let rowEnvironment: ChatListRowEnvironment
    /// app 在前景(scenePhase);不在前景時列表不排程捲動。
    let isSceneActive: Bool
    let model: ConversationModel
    let handle: ChatListHandle
    let rowView: (ChatListRowContent) -> AnyView
    /// 一列長按選單的項目(空陣列表示這一列沒有選單,留給文字選取)。
    let menuEntries: (ChatListRowContent) -> [ChatListMenuEntry]
    /// 避開玻璃導覽列、橫幅與輸入列後的安全區域框(全域座標):列表延伸到玻璃底下,上下留白由它與列表框的差決定。
    let safeAreaFrame: CGRect
    let onShowsJumpToLatestChanged: (Bool) -> Void
    let onVisibleHeightChanged: (Double) -> Void
    /// 捲動卡頓記錄器(沒注入時不記錄)。
    var hitchRecorder: DiagnosticRecorder?
    /// 驗收用:量測閱讀位移(UI 測試;由 app 依啟動設定注入)。
    var tracksReadingDrift = false

    func makeUIViewController(context: Context) -> ChatListViewController {
        let controller = ChatListViewController()
        controller.model = model
        controller.attachment = model.attachList()
        controller.hitchRecorder = hitchRecorder
        controller.tracksReadingDrift = tracksReadingDrift
        handle.jumpToLatestAction = { [weak controller] in controller?.jumpToLatest() }
        handle.inputBarArrangedAction = { [weak controller] in controller?.inputBarArranged() }
        handle.revealAction = { [weak controller] in controller?.reveal(rowID: $0) }
        controller.attachment?.onTimelineUpdate = { [weak controller] update in controller?.receive(update) }
        return controller
    }

    func updateUIViewController(_ controller: ChatListViewController, context: Context) {
        controller.rowView = rowView
        controller.rowEnvironment = rowEnvironment
        controller.setSceneActive(isSceneActive)
        controller.menuEntries = menuEntries
        controller.safeAreaFrame = safeAreaFrame
        controller.onShowsJumpToLatestChanged = onShowsJumpToLatestChanged
        controller.onVisibleHeightChanged = { [handle] height in
            handle.visibleHeight = height
            onVisibleHeightChanged(height)
        }
        controller.updateInsets()
        controller.update(content: content)
    }

    static func dismantleUIViewController(_ controller: ChatListViewController, coordinator: ()) {
        controller.detach()
    }
}

@MainActor
final class ChatListViewController: UIViewController, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    var model: ConversationModel?
    /// 這個列表對聊天的掛載(#1502):收時間軸變更、持有自己的「離開中」。拆掉或釋放時一定歸還。
    var attachment: ChatListAttachment?
    var rowView: (ChatListRowContent) -> AnyView = { _ in AnyView(EmptyView()) }
    /// 列的環境值;與上次套用時不同就讓所有列重畫(內容相等也一樣)。
    var rowEnvironment = ChatListRowEnvironment(inlineSlashNames: [])
    private var appliedRowEnvironment: ChatListRowEnvironment?
    var menuEntries: (ChatListRowContent) -> [ChatListMenuEntry] = { _ in [] }
    var safeAreaFrame: CGRect = .zero
    var onShowsJumpToLatestChanged: (Bool) -> Void = { _ in }
    var onVisibleHeightChanged: (Double) -> Void = { _ in }
    /// 捲動卡頓記錄器(診斷用,只記數字;列表可見且 app 在前景時才量測)。
    var hitchRecorder: DiagnosticRecorder?
    /// 驗收用:量測閱讀位移(UI 測試;由 `ChatListView` 注入)。
    var tracksReadingDrift = false
    private var hitchMonitor: ChatHitchMonitor?
    private var contentSizeObservation: NSKeyValueObservation?

    private let layout = ChatListLayout()
    let sizingProbe = ChatListSizingProbe()
    /// 量過的列高(cell 自適應時寫入、排版估計時讀出)。
    private let heightStore = ChatListHeightStore()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var content = ChatListContent()
    private var hasAppliedContent = false
    private var hasMeasuredInsets = false
    /// 拖曳、鍵盤動畫、選單開著時先留著的最新內容,安全了再套用。
    private var pendingContent: ChatListContent?
    private var isKeyboardAnimating = false
    private var menuTracker = ChatListMenuTracker()
    /// 「選擇」非文字區塊時蓋上去的選取文字(#1524);失去焦點自己移除。
    private weak var blockSelection: BlockSelectionOverlay?
    /// 「選擇」等選單收起(動畫結束)才執行(#1524):選單還在消失時叫編輯選單會失敗或閃。
    private var pendingSelectionPoint: CGPoint?
    private var isMenuOpen: Bool { menuTracker.isOpen }

    /// 定位(#1281):意圖與目標的唯一來源;layout 的位移補償讀同一份。
    private let positioningBox = ChatPositioningBox()
    private var positioning: ChatPositioning {
        get { positioningBox.value }
        set {
            let allowedOlderPage = positioningBox.value.allowsAutomaticOlderPage
            positioningBox.value = newValue
            // 開啟定位剛完成(不論哪條路徑:定位收斂、量到已在最底、使用者手勢):內容比畫面短時不會有任何
            // 捲動來觸發檢查,這裡補一次(#473)。下一輪才檢查,讓這次定位與排版先做完。
            if !allowedOlderPage, newValue.allowsAutomaticOlderPage { scheduleOlderPageCheck() }
        }
    }
    /// app 在前景(scenePhase);不在前景時不下捲動指令,回前景補一次。
    private var isSceneActive = true
    private var positionTask: Task<Void, Never>?
    private var isPositioning = false
    private var keyboardSettleTask: Task<Void, Never>?
    private var lastReportedFollowing = true
    private var lastReportedShowsJump = false
    private var lastReportedVisibleHeight: Double?
    private var lastBoundsHeight: CGFloat = 0
    private var lastBoundsWidth: CGFloat = 0
    private var lastFirstVisibleRowID: String?
    private var reportsScheduled = false
    /// 排了還沒跑的舊頁檢查數、下拉重新整理是否還在讀(`pendingWorkForTesting` 用)。
    private var scheduledOlderPageChecks = 0
    private var isReloading = false
    private var lastApplyAt: TimeInterval?
    private var applyTask: Task<Void, Never>?
    #if DEBUG
    private var driftTracker = ReadingDriftTracker()
    private var dragDriftTracker = DragDriftTracker()
    #endif

    private var userHasDragged = false
    private var autoLoadedPages = 0
    private var isLoadingOlder = false

    /// 釘住的閱讀錨(往上補舊訊息後維持它在畫面上的位置;規則在核心 `ChatListAnchorPin`)。
    private var anchorPin = ChatListAnchorPin()

    /// 目前是不是「跟隨最新」(測試與診斷用)。
    var isFollowingLatest: Bool { positioning.isPinnedToLatest }

    /// 測試用:捲動決策者目前記得的離底距離(決定「跳到最新」鈕)。
    var measuredDistanceFromBottomForTesting: Double { positioning.distanceFromBottom }

    private var isUserDriven: Bool { userDrivenForTesting ?? (collectionView.isDragging || collectionView.isDecelerating) }

    /// 測試用:模擬手指拖動或慣性中(window 測試沒有真的手指)。
    var userDrivenForTesting: Bool?


    // MARK: - 生命週期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.allowsSelection = false
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.keyboardDismissMode = .onDrag
        collectionView.accessibilityIdentifier = "conversation.list"
        view.addSubview(collectionView)
        layout.probe = sizingProbe
        layout.positioning = positioningBox
        layout.isUserDriven = { [weak self] in self?.isUserDriven ?? false }
        layout.isAnchorableItem = { [weak self] item in
            guard let self, let id = dataSource.itemIdentifier(for: IndexPath(item: item, section: 0)) else { return false }
            return ChatListRowPlan.isAnchorable(id)
        }
        if let hitchRecorder {
            hitchMonitor = ChatHitchMonitor(
                recorder: hitchRecorder, scrollView: collectionView, visibleCells: { [weak self] in self?.collectionView.visibleCells.count ?? 0 })
        }

        let registration = UICollectionView.CellRegistration<ChatListCell, String> { [weak self] cell, _, id in
            guard let self, let rowContent = self.content.rows[id] else { return }
            let hosted = self.rowView(rowContent)
            cell.fitTimer = self.hitchMonitor?.fitTimer
            cell.probe = self.sizingProbe
            cell.heightStore = self.heightStore
            cell.rowID = id
            cell.rowKind = rowContent.kind
            cell.lastFittedHeight = nil
            let actions = self.messageActions(for: rowContent, in: cell)
            cell.messageActions = actions
            cell.onHostedHeightChange = { [weak self] id in self?.scheduleRemeasure(id) }
            // 列內容沒變、hosted view 自己變高(圖片載入、展開、非同步區塊)時,UIKit 不一定重新量測:
            // 回報 hosted view 的實際高度,與 cell 最後一次量到的高度不同就排一次重量(`scheduleRemeasure`)。
            cell.contentConfiguration = UIHostingConfiguration {
                // 列自己是一個呈現根:明確宣告聊天容器,不靠外面的環境值。
                hosted.appContainer(.chat).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak cell] height in
                    cell?.hostedHeightReported(height)
                }
                .environment(\.messageAccessibilityActions, MessageAccessibilityActions(actions: actions))
            }
                .margins(.all, 0)
                .margins(.horizontal, 16)
            cell.backgroundConfiguration = .clear()
            cell.automaticallyUpdatesBackgroundConfiguration = false
        }
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }

        contentSizeObservation = collectionView.observe(\.contentSize, options: [.old, .new]) { [weak self] _, change in
            guard let old = change.oldValue, let new = change.newValue, abs(new.height - old.height) > 0.5 else { return }
            MainActor.assumeIsolated {
                self?.hitchMonitor?.note(.contentSizeChange(points: Double(new.height - old.height)))
                self?.sampleDragDrift()
                self?.contentSizeChanged()
            }
        }

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged)
        collectionView.refreshControl = refresh

        // 點訊息區收起鍵盤(#329);不取消觸控,連結、卡片與按鈕的點擊照常。
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        collectionView.addGestureRecognizer(tap)

        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChangeFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: ChatListViewController, _) in
            controller.configureHeightCache()
            controller.collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    /// 列表正在離開畫面(`viewWillDisappear` 到再出現之間):新內容先留著,不在轉場裡做版面計算。
    private var isLeaving = false

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        resumeAfterLeaving()
    }

    private func resumeAfterLeaving() {
        guard isLeaving else { return }
        isLeaving = false
        attachment?.setLeaving(false)
        applyPendingContentIfSafe()
        if !remeasureIDs.isEmpty { scheduleRemeasure(nil) }
    }

    // MARK: - hosted view 自己變高後重量

    private var remeasureIDs = Set<String>()
    private var remeasureTask: Task<Void, Never>?

    /// 某一列的 hosted view 高度與 cell 最後量到的不同:下一輪(不在 SwiftUI 的更新裡)讓那一列重新自適應。
    /// 同一輪的多列合併成一次;離開畫面期間先留著,回來再做。
    private func scheduleRemeasure(_ id: String?) {
        if let id { remeasureIDs.insert(id) }
        guard remeasureTask == nil, !remeasureIDs.isEmpty else { return }
        remeasureTask = Task { [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            remeasureTask = nil
            // 手指拖動、慣性中不重量:位移補償會與手勢互相打架(`DragDriftTracker`),停下來(`resumeRemeasureIfIdle`)再做。
            guard !isLeaving else { return }
            let ids = remeasureIDs
            remeasureIDs = []
            remeasureRows(ids)
        }
    }

    /// hosted view 自己變高(或變矮)後:把剛量到的真實高度直接寫進高度記錄,layout 一次以真實高度重排,
    /// 位移補償(跟隨最新貼底、閱讀中讓讀者看的列留在原位)全由 layout 負責(`invalidateForMeasuredHeights`)。
    /// 不再作廢高度、讓畫面上的 cell 以估計高度先排一遍再自適應修正:那條路徑要兩輪排版才收斂,
    /// 兩輪之間 cell 與 layout 的位置不一致(實測:圖片／PDF 卡片載入後,可見 cell 停在舊位置、與 layout 差上百 pt)。
    /// hosted view 回報的高度常是首次排版的暫態(開啟時一列列穩定下來):這裡再量一次,
    /// 與 cell 目前的高度真的不同才處理;沒顯示的列不處理(顯示時本來就會量)。
    private func remeasureRows(_ ids: Set<String>) {
        guard collectionView != nil else { return }
        var anyChanged = false
        for id in ids {
            guard let indexPath = dataSource.indexPath(for: id), let cell = collectionView.cellForItem(at: indexPath) as? ChatListCell else {
                continue
            }
            let needed = cell.contentView.systemLayoutSizeFitting(
                CGSize(width: cell.bounds.width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            guard abs(needed - cell.bounds.height) > 1 else { continue }
            heightStore.record(id: id, kind: cell.rowKind, height: Double(needed))
            cell.lastFittedHeight = Double(needed)
            anyChanged = true
        }
        guard anyChanged else { return }
        layout.invalidateForMeasuredHeights()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        resumeAfterLeaving()
        hitchRecorder?.setSceneActive(isSceneActive)
        updateHitchWorkingFlag()
        hitchMonitor?.appear()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isLeaving = true
        attachment?.setLeaving(true)
        hitchMonitor?.disappear()
    }

    private func updateHitchWorkingFlag() {
        hitchRecorder?.setAgentWorking(model?.agentStatus == .working)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = collectionView.bounds
        if bounds.width != lastBoundsWidth {
            lastBoundsWidth = bounds.width
            layout.updateWidth(bounds.width)
            configureHeightCache()
        }
        if bounds.height != lastBoundsHeight {
            let isFirstLayout = lastBoundsHeight == 0
            lastBoundsHeight = bounds.height
            if !isFirstLayout { positioning.receive(.viewportChanged) }
        }
        updateInsets()
        positionNow()
        reportMeasurement()
    }

    /// 內容高度變了(列被量到實際高度、內容併入)而位移沒變時 `scrollViewDidScroll` 不會來:
    /// 離底距離要重量(列高估計大幅改變時,layout 先補位移、此刻 `contentSize` 還是舊的,`scrollViewDidScroll` 量到的離底距離是負的),
    /// 再問定位要不要補貼底(貼最新時,量到變遠就是還沒收斂)。
    private func contentSizeChanged() {
        guard hasAppliedContent, !isUserDriven, collectionView != nil else { return }
        positioning.receive(.measured(distanceFromBottom: distanceFromBottom))
        schedulePositioning()
        scheduleStateReports()
    }

    private func configureHeightCache() {
        let category = collectionView.traitCollection.preferredContentSizeCategory
        let defaultHeight = UIFontMetrics(forTextStyle: .body).scaledValue(for: 60, compatibleWith: collectionView.traitCollection)
        heightStore.configure(width: Double(layout.estimatedItemSize.width), category: category.rawValue, defaultHeight: Double(defaultHeight))
    }

    /// 排版用的估計高度:量過的列用量到的高度,沒量過的用同種列的平均(寬度固定為 layout 的列寬)。
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let width = layout.estimatedItemSize.width
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return CGSize(width: width, height: 60) }
        return CGSize(width: width, height: CGFloat(heightStore.estimate(for: id, kind: content.rows[id]?.kind ?? "entry")))
    }

    /// 列表延伸到玻璃導覽列、橫幅與輸入列底下:上下 inset 是列表框與安全區域框的差(DESIGN.md:內容從玻璃底下捲過去)。
    func updateInsets() {
        guard isViewLoaded, collectionView != nil, view.window != nil, safeAreaFrame != .zero else { return }
        let listFrame = view.convert(view.bounds, to: nil)
        let measured = ChatListInsetMath.insets(
            listMinY: listFrame.minY, listMaxY: listFrame.maxY, safeMinY: safeAreaFrame.minY, safeMaxY: safeAreaFrame.maxY)
        let target = UIEdgeInsets(top: measured.top, left: 0, bottom: measured.bottom, right: 0)
        let current = collectionView.contentInset
        guard target != current || !hasMeasuredInsets else { return }
        let wasAtTopEdge = collectionView.contentOffset.y <= -current.top + 0.5
        let wasMeasured = hasMeasuredInsets
        hasMeasuredInsets = true
        collectionView.contentInset = target
        collectionView.verticalScrollIndicatorInsets = target
        // inset 改變不影響任何列的高度,只影響可見高度與貼底位移,所以用保留列高的失效:
        // 整份 `invalidateLayout()` 會讓 flow layout 丟掉量好的列高、回頭用 delegate 的估計高度重排,
        // 那一刻內容總高只剩估計值,最後一列(提問卡)被算到很上面,鍵盤升起時「自行輸入」的文字框
        // 落在不對的位置而整片空白(#1374)。字級、寬度改變與列高重量仍走整份失效(真的要重量)。
        let context = UICollectionViewFlowLayoutInvalidationContext()
        context.invalidateFlowLayoutDelegateMetrics = false
        context.invalidateFlowLayoutAttributes = false
        layout.invalidateLayout(with: context)
        // 有釘住的閱讀錨(往上補讀、重新整理中):位置由「維持錨點」決定,貼頂會在它還原之後把畫面拉回頂端。
        positioning.receive(.topInsetChanged(wasAtTopEdge: wasAtTopEdge && anchorPin.anchor == nil))
        if wasMeasured, target.bottom != current.bottom {
            positioning.receive(.viewportChanged)
        }
        positionNow()
        reportMeasurement()
    }

    func detach() {
        hitchMonitor?.teardown()
        hitchMonitor = nil
        contentSizeObservation = nil
        attachment?.detach()
        positionTask?.cancel()
        applyTask?.cancel()
        keyboardSettleTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - 內容

    /// 收到新內容:拖曳、鍵盤動畫、選單開著時先留著最新一份,安全了再套用(spec #480)。
    func update(content newContent: ChatListContent) {
        loadViewIfNeeded()
        if hasAppliedContent, newContent == content, rowEnvironment == appliedRowEnvironment {
            pendingContent = nil
            return
        }
        hitchMonitor?.note(.contentUpdate)
        updateHitchWorkingFlag()
        if hasAppliedContent, shouldDeferApply {
            pendingContent = newContent
            return
        }
        let delay = hasAppliedContent
            ? ChatListApplyBatch.delay(
                now: ProcessInfo.processInfo.systemUptime, lastApplyAt: lastApplyAt, interval: ChatListApplyBatch.interval)
            : 0
        if delay > 0 {
            pendingContent = newContent
            scheduleApply(after: delay)
            return
        }
        pendingContent = nil
        apply(newContent)
    }

    /// 內容約每 100 ms 才套用一次;間隔未滿時留著最新一份,滿了再套。
    private func scheduleApply(after delay: TimeInterval) {
        guard applyTask == nil else { return }
        applyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            applyTask = nil
            applyPendingContentIfSafe()
        }
    }

    private var shouldDeferApply: Bool {
        ChatListApplyGate.shouldDefer(
            isFirstApply: !hasAppliedContent, isUserDriven: isUserDriven, isKeyboardAnimating: isKeyboardAnimating, isMenuOpen: isMenuOpen,
            isLeaving: isLeaving)
    }

    /// 暫存的內容在安全時套用(拖曳結束、鍵盤動畫結束)。
    private func applyPendingContentIfSafe() {
        guard let pendingContent, !shouldDeferApply else { return }
        self.pendingContent = nil
        guard pendingContent != content || rowEnvironment != appliedRowEnvironment else { return }
        apply(pendingContent)
    }

    /// 套用新內容:順序與內容的差異交給 diffable;閱讀中時維持畫面上第一列的位置。
    private func apply(_ newContent: ChatListContent) {
        dismissBlockSelection()
        let previous = content
        let anchor = resolveAnchor()
        content = newContent
        lastApplyAt = ProcessInfo.processInfo.systemUptime
        hasAppliedContent = true

        let environmentChanged = appliedRowEnvironment.map { $0 != rowEnvironment } ?? false
        appliedRowEnvironment = rowEnvironment
        let reconfigureIDs = ChatListRowPlan.reconfigureIDs(previous: previous.rows, current: newContent.rows, environmentChanged: environmentChanged)
        let snapshot = incrementedSnapshot(to: newContent.ids, reconfiguring: reconfigureIDs)
        heightStore.invalidate(reconfigureIDs)
        heightStore.prune(keeping: Set(newContent.ids))
        hitchMonitor?.note(.batchApply)
        hitchMonitor?.note(.reconfigure(count: reconfigureIDs.count))
        dataSource.apply(snapshot, animatingDifferences: false)
        collectionView.layoutIfNeeded()
        trace("  apply rows=\(newContent.ids.count) anchor=\(anchor.map { String($0.rowID.suffix(6)) } ?? "nil") screenY=\(Int(anchor?.screenY ?? -1)) y=\(Int(collectionView.contentOffset.y)) loading=\(isOlderPageLoading)")
        positioning.receive(.contentApplied(anchorRowID: anchor?.rowID, hasContent: !newContent.ids.isEmpty))
        // 第一次有內容:先定位到最底再量測、判斷補讀舊頁(還停在頂端時會誤以為在讀最舊的內容而一路補讀)。
        if previous.ids.isEmpty, !newContent.ids.isEmpty { positionNow() }
        reportMeasurement()
        checkOlderPage()
        positionNow()
    }

    /// 目前的 snapshot 依序套用有序增量(#765):順序沒變的列原地保留,只刪、插、重畫有變的列。
    private func incrementedSnapshot(to ids: [String], reconfiguring changedIDs: [String]) -> NSDiffableDataSourceSnapshot<Int, String> {
        var snapshot = dataSource.snapshot()
        if snapshot.sectionIdentifiers.isEmpty { snapshot.appendSections([0]) }
        let increment = ChatListIncrement.between(previous: snapshot.itemIdentifiers, current: ids, changedIDs: changedIDs)
        for operation in increment.operations {
            switch operation {
            case .delete(let deletedIDs):
                snapshot.deleteItems(deletedIDs)
            case .insert(let insertedIDs, let afterID):
                if let afterID {
                    snapshot.insertItems(insertedIDs, afterItem: afterID)
                } else if let firstID = snapshot.itemIdentifiers.first {
                    snapshot.insertItems(insertedIDs, beforeItem: firstID)
                } else {
                    snapshot.appendItems(insertedIDs, toSection: 0)
                }
            }
        }
        snapshot.reconfigureItems(increment.reconfiguredIDs)
        return snapshot
    }

    /// 時間軸的變更(來自聊天 model):餵定位;列表內容套用後(`apply`)才輪到「維持位置」。
    func receive(_ update: ConversationTimeline.Update) {
        note(positioning.receive(.timeline(update)))
        reportFollowing()
        schedulePositioning()
    }

    /// 「跳到最新」鈕。下拉重新整理後不跳:定位依 `.refreshed` 在閱讀中維持原位。
    func jumpToLatest() {
        note(positioning.receive(.jumpToLatest))
        reportFollowing()
        schedulePositioning()
    }

    /// 搜尋命中:捲到那一列,並進入閱讀。
    func reveal(rowID: String) {
        note(positioning.receive(.revealRow(id: rowID)))
        reportFollowing()
        schedulePositioning()
    }

    /// 輸入列上方的元素重新安排(註記卡、建議提示詞收放)。
    func inputBarArranged() {
        positioning.receive(.viewportChanged)
        schedulePositioning()
    }

    /// 意圖改變時留診斷記錄(只有類別與原因,不含內容)。
    private func note(_ change: ChatPositioning.IntentChange?) {
        guard let change else { return }
        hitchRecorder?.positioningChanged(from: change.from.kind, to: change.to.kind, cause: change.cause.rawValue)
    }

    // MARK: - 錨點

    private var visibleTop: Double {
        collectionView.contentOffset.y + collectionView.adjustedContentInset.top
    }

    /// 這次套用要維持的錨;跟隨最新時沒有(由捲動決策者捲到底)。
    private func resolveAnchor() -> ChatListScrollAnchor? {
        let candidate = hasAppliedContent && !positioning.isPinnedToLatest ? captureAnchor() : nil
        return anchorPin.resolve(
            candidate: candidate, at: ProcessInfo.processInfo.systemUptime, holdsPin: isOlderPageLoading,
            isPresent: { [self] id in dataSource.indexPath(for: id) != nil })
    }

    /// 往上補讀的頁還在讀(控制器自己觸發的,或 model 的狀態是載入中):釘住的錨不過期(#1097)。
    private var isOlderPageLoading: Bool { isLoadingOlder || model?.older == .loading }

    private func captureAnchor() -> ChatListScrollAnchor? {
        ChatListScrollAnchor.capture(
            rows: visibleRowFrames(), visibleTop: visibleTop, visibleBottom: visibleTop + visibleHeight,
            insetTop: Double(collectionView.adjustedContentInset.top))
    }

    /// 畫面上的列,加上緊接在畫面下方的 3 列(畫面上只有「更早」列時,錨退回下方最近的對話列)。
    private func visibleRowFrames() -> [ChatListLayoutMath.RowFrame] {
        let visibleItems = collectionView.indexPathsForVisibleItems.map(\.item)
        let last = visibleItems.max() ?? -1
        let count = dataSource.snapshot().numberOfItems
        let items = visibleItems + (last >= 0 ? Array((last + 1)..<min(count, last + 4)) : [])
        return items.compactMap { item -> ChatListLayoutMath.RowFrame? in
            let indexPath = IndexPath(item: item, section: 0)
            guard let id = dataSource.itemIdentifier(for: indexPath), let frame = layout.layoutAttributesForItem(at: indexPath)?.frame else {
                return nil
            }
            return ChatListLayoutMath.RowFrame(id: id, minY: Double(frame.minY), maxY: Double(frame.maxY))
        }
    }

    /// 閱讀的錨:頂緣看得到的第一列(跨過可見頂緣的列量到高度時往上長,不能當錨;`ChatListLayoutMath.readingAnchor`)。
    private func readingAnchorRow() -> (id: String, minY: Double)? {
        let anchorable = visibleRowFrames().filter { ChatListRowPlan.isAnchorable($0.id) }
        let anchor = ChatListLayoutMath.readingAnchor(in: anchorable, visibleTop: visibleTop, visibleBottom: visibleTop + visibleHeight)
        return anchor.map { (id: $0.id, minY: $0.minY) }
    }

    /// 測試用:此刻會被選為閱讀錨的列(與套用內容時同一個規則)與它在畫面(列表框)上的 y。
    var readingAnchorForTesting: (id: String, screenY: Double)? {
        captureAnchor().map { (id: $0.rowID, screenY: $0.screenY) }
    }

    /// 測試用觀察點:程式化捲動釋放了「已釘住的錨」時呼叫。釋放後下一次內容套用會立刻重新釘住,
    /// 輪詢 `pinnedAnchorForTesting` 抓不到那個 nil 的瞬間,所以由測試端自己數事件。
    var onPinReleasedForTesting: (() -> Void)?

    /// 測試用:還有舊頁時檢查過幾次要不要讀(含開啟定位前被擋下的)、真的開始讀了幾次,以及現在准不准自動補讀。
    private(set) var olderPageChecksForTesting = 0
    private(set) var olderPageLoadsForTesting = 0
    var allowsAutomaticOlderPageForTesting: Bool { positioning.allowsAutomaticOlderPage }

    /// 測試用:列表自己還排著、還沒做完的事(空陣列 = 控制器這邊沒有要做的了);iOS 專用測試用它判斷「停穩」(#1676)。
    /// 這些都是 private 的排程狀態,畫面上讀不到,只靠版面是否改變會在「排了還沒做」的空檔誤判停穩。
    /// **控制器新增任何延後執行的工作都要列在這裡。**
    /// `includingLoads: false`:測試刻意扣住讀取(往上補讀舊頁、下拉重新整理)時,它本來就停在讀取中。
    func pendingWorkForTesting(includingLoads: Bool = true) -> [String] {
        var pending: [String] = []
        if pendingContent != nil || applyTask != nil { pending.append("有待套用的內容") }
        if positionTask != nil { pending.append("有排程中的定位") }
        if remeasureTask != nil || !remeasureIDs.isEmpty { pending.append("有待重量的列高") }
        if reportsScheduled { pending.append("有排程中的狀態回報") }
        if scheduledOlderPageChecks > 0 { pending.append("有排程中的舊頁檢查") }
        if includingLoads, isOlderPageLoading { pending.append("往上補讀中") }
        if includingLoads, isReloading { pending.append("下拉重新整理中") }
        if pendingSelectionPoint != nil { pending.append("有待做的文字選取") }
        if isScrollAnimating { pending.append("捲動動畫中") }
        if isKeyboardAnimating { pending.append("鍵盤動畫中") }
        return pending
    }

    /// 測試用:目前釘住的閱讀錨。
    var pinnedAnchorForTesting: ChatListScrollAnchor? { anchorPin.anchor }

    /// 測試用:某一列目前在畫面上的 y。
    func screenY(ofRow id: String) -> Double? {
        guard let indexPath = dataSource.indexPath(for: id), let frame = layout.layoutAttributesForItem(at: indexPath)?.frame else { return nil }
        return Double(frame.minY - collectionView.contentOffset.y)
    }

    private func restore(_ anchor: ChatListScrollAnchor) {
        guard let indexPath = dataSource.indexPath(for: anchor.rowID), let frame = layout.layoutAttributesForItem(at: indexPath)?.frame else { return }
        // 還原的位置只能在可捲範圍內:錨上方的列高暫時變小(補讀中的「更早」列)時,算出的位置會超出頂端,
        // 超出後畫面上沒有任何列,錨就量不到而被清掉(#1281)。
        let minOffset = -Double(collectionView.adjustedContentInset.top)
        let rawTarget = anchor.targetOffset(newRowMinY: Double(frame.minY))
        let target = min(max(rawTarget, minOffset), max(minOffset, bottomTarget()))
        trace("  restore row=\(anchor.rowID.suffix(6)) screenY=\(Int(anchor.screenY)) minY=\(Int(frame.minY)) target=\(Int(target)) from=\(Int(collectionView.contentOffset.y)) rows=\(content.ids.count)")
        if abs(target - collectionView.contentOffset.y) > 0.5 {
            hitchMonitor?.note(.offsetCorrection(points: target - collectionView.contentOffset.y))
            sizingProbe.noteProgrammaticOffset(points: target - collectionView.contentOffset.y)
            collectionView.contentOffset.y = target
        }
    }

    // MARK: - 定位:每次排版完問目標,做到收斂

    /// app 前景狀態改變(由 SwiftUI 的 scenePhase 傳來):進背景不下捲動指令,回前景補一次定位。
    func setSceneActive(_ isActive: Bool) {
        hitchRecorder?.setSceneActive(isActive)
        guard isSceneActive != isActive else { return }
        isSceneActive = isActive
        if isActive { schedulePositioning() } else { positionTask?.cancel(); positionTask = nil }
    }

    /// 排定一次定位(下一輪主執行緒;同一輪的多次要求合併成一次)。沒有時間參數:排版量準後 `contentSize` 變動會再要求一次。
    private func schedulePositioning() {
        guard isSceneActive, positionTask == nil else { return }
        positionTask = Task { [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            positionTask = nil
            positionNow()
        }
    }

    /// 同一次更新內立刻定位(內容套用、開啟、inset 改變時,不能多等一個畫面)。
    private func positionNow() {
        guard isSceneActive, !isPositioning, collectionView != nil, hasAppliedContent, hasMeasuredInsets,
              collectionView.bounds.height > 0, !isUserDriven else { return }
        isPositioning = true
        defer { isPositioning = false }
        // 每一輪問目標、執行;回 nil(已在目標,或被擋下)就是收斂。每一輪至少讓一列量準,所以最多列數加一輪。
        var rounds = 0
        while rounds <= content.ids.count + 1 {
            rounds += 1
            collectionView.layoutIfNeeded()
            let before = collectionView.contentOffset.y
            guard let target = positioning.nextTarget(distanceFromBottom: bottomOffsetGap) else { return }
            perform(target)
            // 位移沒動、也沒開動畫:排版不會再變,結束。維持位置的目標不連續執行:列高在之後才量準,
            // 內容尺寸改變時(`contentSizeChanged`)定位會再被要求維持一次。
            guard case .bottom = target else { return }
            if collectionView.contentOffset.y == before, !isScrollAnimating { return }
        }
    }

    /// 測試用:這個控制器執行過的定位目標與還原過程(最多 200 筆;只在 DEBUG 記,出貨版不組字串)。
    private(set) var targetLogForTesting: [String] = []

    private func trace(_ line: @autoclosure () -> String) {
        #if DEBUG
        if targetLogForTesting.count < 200 { targetLogForTesting.append(line()) }
        #endif
    }

    private func perform(_ target: ChatPositioning.Target) {
        trace("\(target) intent=\(positioning.intent.kind) gap=\(Int(bottomOffsetGap)) y=\(Int(collectionView.contentOffset.y))")
        switch target {
        case .bottom, .row:
            // 程式化捲動(貼底、跳到最新、搜尋命中):釘住的閱讀錨作廢(#923)。
            if anchorPin.anchor != nil { onPinReleasedForTesting?() }
            anchorPin.releaseForProgrammaticScroll()
        case .keepVisible, .topEdge:
            // `.topEdge` 只是上方 inset 改變後維持貼頂的維護動作,不是新的捲動目標:
            // 往上補讀(載入中頁首列出現、inset 改變)時它會先於 `.keepVisible` 到,釋放釘住的錨
            // 會讓之後的還原失效,補讀後錨點列位移整段(#1097)。
            break
        }
        switch target {
        case .bottom(let animated):
            scrollToBottom(animated: animated)
        case .row(let id, let animated):
            scrollToRow(id: id, animated: animated)
        case .topEdge:
            setOffsetY(-collectionView.adjustedContentInset.top, animated: false)
        case .keepVisible(let rowID):
            if let anchor = anchorPin.restorable(rowID: rowID, at: ProcessInfo.processInfo.systemUptime, holdsPin: isOlderPageLoading) {
                restore(anchor)
            } else {
                // 釘住的錨過期或不是這一列:不再維持位置。
                positioning.receive(.anchorExpired)
            }
        }
    }

    private var isScrollAnimating = false

    private func bottomTarget() -> Double {
        let inset = collectionView.adjustedContentInset
        return ChatListLayoutMath.bottomOffset(
            contentHeight: layout.collectionViewContentSize.height, boundsHeight: collectionView.bounds.height,
            insetTop: inset.top, insetBottom: inset.bottom)
    }

    /// 離最底還差多少 pt(以排版為準)。
    private var bottomOffsetGap: Double {
        bottomTarget() - Double(collectionView.contentOffset.y)
    }

    private func scrollToBottom(animated: Bool) {
        goToOffset(animated: animated) { [self] in bottomTarget() }
    }

    /// 捲到指定列(底緣停在可見底緣);找不到列或它就是最後一列時等同捲到底。
    private func scrollToRow(id: String, animated: Bool) {
        guard id != content.ids.last, dataSource.indexPath(for: id) != nil else {
            scrollToBottom(animated: animated)
            return
        }
        goToOffset(animated: animated) { [self] in
            guard let indexPath = dataSource.indexPath(for: id), let frame = layout.layoutAttributesForItem(at: indexPath)?.frame else {
                return bottomTarget()
            }
            let inset = collectionView.adjustedContentInset
            return ChatListLayoutMath.offsetShowingRowBottom(
                rowMaxY: frame.maxY, boundsHeight: collectionView.bounds.height, insetTop: inset.top, insetBottom: inset.bottom,
                contentHeight: layout.collectionViewContentSize.height)
        }
    }

    /// 捲到 `goal()` 算出的位置:距離不遠且要動畫才用動畫(落地由 `scrollViewDidEndScrollingAnimation` 通知定位);
    /// 否則直接跳,目的地的列這時才被量到實際高度、內容高度會變,對準到目標不再變為止(每次迴圈至少讓一列量準,所以以列數為界)。
    private func goToOffset(animated: Bool, goal: () -> Double) {
        collectionView.layoutIfNeeded()
        var current = goal()
        let animates = ChatListLayoutMath.animatesJump(
            wanted: animated && !UIAccessibility.isReduceMotionEnabled, distance: current - Double(collectionView.contentOffset.y),
            visibleHeight: visibleHeight)
        if animates {
            isScrollAnimating = true
            positioning.receive(.scrollAnimation(isRunning: true))
            setOffsetY(current, animated: true)
            return
        }
        for _ in 0...content.ids.count {
            setOffsetY(current, animated: false)
            collectionView.layoutIfNeeded()
            let next = goal()
            if abs(next - current) <= 0.5 { return }
            current = next
        }
    }

    private func setOffsetY(_ target: Double, animated: Bool) {
        guard abs(target - collectionView.contentOffset.y) > 0.5 else { return }
        hitchMonitor?.note(.offsetCorrection(points: target - collectionView.contentOffset.y))
        sizingProbe.noteProgrammaticOffset(points: target - collectionView.contentOffset.y)
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: target), animated: animated)
    }

    // MARK: - 量測與回報

    /// 可見高度:列表框扣掉上下 inset(玻璃導覽列與輸入列底下的部分)。
    private var visibleHeight: Double {
        let inset = collectionView.adjustedContentInset
        return Double(collectionView.bounds.height - inset.top - inset.bottom)
    }

    private var distanceFromBottom: Double {
        collectionView.contentSize.height - visibleHeight - collectionView.adjustedContentInset.top - collectionView.contentOffset.y
    }

    /// 量測:決策者的輸入同步更新;交給 SwiftUI 的回報延後(`scheduleStateReports`)。
    private func reportMeasurement() {
        guard collectionView != nil else { return }
        let firstVisible = readingAnchorRow()?.id
        if firstVisible != lastFirstVisibleRowID {
            lastFirstVisibleRowID = firstVisible
            positioning.receive(.firstVisibleRowChanged(id: firstVisible))
        }
        #if DEBUG
        trackReadingDrift()
        #endif
        scheduleStateReports()
    }

    /// 回報給 SwiftUI 的狀態(「跳到最新」鈕、可見高度)延後到這次更新與排版結束後,同一批只送一次。
    /// 主執行緒更新規則(#492,看門狗 0x8BADF00D 殺掉過):週期性更新與輪詢一律以 `scenePhase == .active` 為條件;
    /// UIKit 橋接的 `updateUIView`／`layoutSubviews` 內不同步改 SwiftUI 狀態或焦點,延後到更新結束後、同一狀態合併成一次。
    private func scheduleStateReports() {
        guard !reportsScheduled else { return }
        reportsScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            reportsScheduled = false
            deliverStateReports()
        }
    }

    private func deliverStateReports() {
        guard collectionView != nil else { return }
        let showsJump = positioning.distanceFromBottom > ChatPositioning.nearBottomThreshold
        if showsJump != lastReportedShowsJump {
            lastReportedShowsJump = showsJump
            onShowsJumpToLatestChanged(showsJump)
        }
        let height = visibleHeight
        if height != lastReportedVisibleHeight {
            lastReportedVisibleHeight = height
            onVisibleHeightChanged(height)
        }
    }

    #if DEBUG
    /// 驗收用量測(UI 測試讀 `conversation.list` 的 value):閱讀中停下後基準列在螢幕上(與閱讀錨同一語意)的最大位移,實際上下 inset 與列數(測試用來等內容真的接上,不靠固定秒數)。
    private func trackReadingDrift() {
        guard tracksReadingDrift else { return }
        if isUserDriven || positioning.isPinnedToLatest {
            driftTracker.clear()
        } else if driftTracker.baselineRowID == nil {
            if let top = readingAnchorRow() { driftTracker.setBaseline(rowID: top.id, screenY: top.minY - Double(collectionView.contentOffset.y)) }
        } else if let rowID = driftTracker.baselineRowID, let indexPath = dataSource.indexPath(for: rowID),
                  let frame = layout.layoutAttributesForItem(at: indexPath)?.frame {
            driftTracker.observe(screenY: Double(frame.minY - collectionView.contentOffset.y))
        }
        let drift = driftTracker.baselineRowID == nil ? "none" : String(format: "%.1f", driftTracker.maxDrift)
        let inset = collectionView.adjustedContentInset
        collectionView.accessibilityValue = String(
            format: "drift=%@ jumps=%d fires=%d insetTop=%.1f insetBottom=%.1f rows=%d dist=%.1f follow=%d", drift, dragDriftTracker.jumpCount,
            dragGrowthFireCount, inset.top, inset.bottom, dataSource.snapshot().numberOfItems, distanceFromBottom, positioning.isPinnedToLatest ? 1 : 0)
    }
    #endif

    #if DEBUG
    /// 驗收用(UI 測試以啟動參數 `-uiTestingGrowOffscreenRowsWhileDragging YES` 開啟,只在 `tracksReadingDrift` 時有效):
    /// 手指拖動或慣性中,每移動 150pt 就讓讀者上方畫面外(沒有 cell)最近的 6 列各變高 100pt 並走量測後的重排,共 6 次,
    /// 模擬「畫面外的列從估計值變成實測值」。UI 測試以 `jumps=`(讀者那列與手指不等速的次數)確認讀者那列沒有被推動。
    private var dragGrowthLastOffset: CGFloat?
    private(set) var dragGrowthFireCount = 0

    private func growOffscreenRowsWhileDragging() {
        guard tracksReadingDrift, UserDefaults.standard.bool(forKey: "uiTestingGrowOffscreenRowsWhileDragging"),
              collectionView.isDragging || collectionView.isDecelerating, dragGrowthFireCount < 6 else { return }
        let offset = collectionView.contentOffset.y
        guard let last = dragGrowthLastOffset else { dragGrowthLastOffset = offset; return }
        guard abs(offset - last) > 150 else { return }
        dragGrowthLastOffset = offset
        guard let anchor = readingAnchorRow(), let anchorPath = dataSource.indexPath(for: anchor.id) else { return }
        let rows = (0..<anchorPath.item).reversed().compactMap { item -> String? in
            let path = IndexPath(item: item, section: 0)
            return collectionView.cellForItem(at: path) == nil ? dataSource.itemIdentifier(for: path) : nil
        }.prefix(6)
        guard !rows.isEmpty else { return }
        dragGrowthFireCount += 1
        for id in rows {
            let kind = content.rows[id]?.kind ?? "entry"
            // 用獨立的 kind 記錄,不去動同種列的平均(平均一變,所有沒量過的列估計都跟著變,位移會大到蓋掉這個實驗)。
            heightStore.record(id: id, kind: "dragGrowth", height: heightStore.estimate(for: id, kind: kind) + 100)
        }
        layout.invalidateForMeasuredHeights()
    }
    #endif

    /// 手指按著時取樣:正在讀的列要跟著手指走(驗收用,UI 測試讀 `jumps=`)。
    private func sampleDragDrift() {
        #if DEBUG
        guard tracksReadingDrift, collectionView != nil else { return }
        let gestureState = collectionView.panGestureRecognizer.state
        guard DragDriftTracker.shouldSample(
            isTracking: collectionView.isTracking, isGestureActive: gestureState == .began || gestureState == .changed) else { return }
        let offsetY = Double(collectionView.contentOffset.y)
        let isOverscrolled = offsetY < -Double(collectionView.adjustedContentInset.top) || offsetY > bottomTarget()
        let anchor = readingAnchorRow()
        dragDriftTracker.observe(
            rowID: anchor?.id, screenY: (anchor?.minY ?? 0) - offsetY,
            fingerTranslation: Double(collectionView.panGestureRecognizer.translation(in: view).y), isOverscrolled: isOverscrolled)
        #endif
    }

    private func reportFollowing() {
        let pinned = positioning.isPinnedToLatest
        guard pinned != lastReportedFollowing else { return }
        lastReportedFollowing = pinned
        model?.isFollowingLatest = pinned
    }

    private func scheduleOlderPageCheck() {
        scheduledOlderPageChecks += 1
        Task { [weak self] in
            await Task.yield()
            self?.scheduledOlderPageChecks -= 1
            guard let self, hasAppliedContent, collectionView != nil else { return }
            checkOlderPage()
        }
    }

    /// 距頂端 ≤ 1 個畫面高就讀上一頁;內容還不夠填滿畫面時不必等使用者拖動(有頁數上限,#473)。
    private func checkOlderPage() {
        guard let model, model.older == .available, !isLoadingOlder else { return }
        olderPageChecksForTesting += 1
        guard positioning.allowsAutomaticOlderPage else { return }
        let wants = ChatListOlderPageTrigger.wantsOlderPage(
            distanceFromTop: visibleTop,
            containerHeight: visibleHeight,
            contentHeight: Double(collectionView.contentSize.height),
            userHasDragged: userHasDragged, autoLoadedPages: autoLoadedPages, autoLoadLimit: ConversationModel.maximumAutoLoadPages)
        guard wants else { return }
        if !userHasDragged { autoLoadedPages += 1 }
        isLoadingOlder = true
        olderPageLoadsForTesting += 1
        hitchRecorder?.setOlderLoading(true)
        Task { [weak self] in
            await model.loadOlder()
            self?.isLoadingOlder = false
            self?.hitchRecorder?.setOlderLoading(false)
            self?.checkOlderPage()
        }
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dismissBlockSelection()
        userHasDragged = true
        anchorPin.release()
        isScrollAnimating = false
        positioning.receive(.scrollAnimation(isRunning: false))
        positioning.receive(.userBeganDragging)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard hasAppliedContent else { return }
        #if DEBUG
        growOffscreenRowsWhileDragging()
        #endif
        sampleDragDrift()
        if isUserDriven {
            note(positioning.receive(.userScrolled(distanceFromBottom: distanceFromBottom)))
        } else {
            // 排版或程式造成的位移:只更新量測,不碰意圖;貼最新卻被留在離底很遠的位置,定位會補。
            positioning.receive(.measured(distanceFromBottom: distanceFromBottom))
            schedulePositioning()
        }
        reportFollowing()
        reportMeasurement()
        checkOlderPage()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        #if DEBUG
        dragDriftTracker.endDrag()
        #endif
        guard !decelerate else { return }
        note(positioning.receive(.userEndedDragging(distanceFromBottom: distanceFromBottom)))
        applyPendingContentIfSafe()
        reportFollowing()
        reportMeasurement()
        schedulePositioning()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        note(positioning.receive(.userEndedDragging(distanceFromBottom: distanceFromBottom)))
        applyPendingContentIfSafe()
        reportFollowing()
        reportMeasurement()
        schedulePositioning()
    }

    /// 動畫捲到底的途中列高又被量準了:落地後交給定位判斷要不要再貼一次底部。
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isScrollAnimating = false
        positioning.receive(.scrollAnimation(isRunning: false))
        positioning.receive(.measured(distanceFromBottom: distanceFromBottom))
        positionNow()
    }

    // MARK: - 長按選單

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint)
        -> UIContextMenuConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath), let rowContent = content.rows[id] else { return nil }
        let entries = menuEntries(rowContent)
        guard !entries.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { [weak self] _ in
            let actions = entries.map { entry in
                UIAction(
                    title: entry.item.presentation.title, image: UIImage(systemName: entry.item.presentation.symbolName),
                    attributes: entry.item.presentation.isDestructive ? .destructive : []
                ) { _ in
                    if entry.selectsText {
                        self?.requestSelectMessageText(at: point)
                    } else if let shareURL = entry.shareURL {
                        self?.presentShare(shareURL, from: indexPath)
                    } else if let shareText = entry.shareText {
                        self?.presentShare(shareText, from: indexPath)
                    } else {
                        entry.perform()
                    }
                }
            }
            return UIMenu(children: actions)
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        menuChanged(isOpen: true)
    }

    /// 選單收起的動畫結束後才算關閉:預覽飛回原處時列表不能動。
    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        guard let animator else {
            menuChanged(isOpen: false)
            runPendingSelection()
            return
        }
        animator.addCompletion { [weak self] in
            Task { @MainActor in
                self?.menuChanged(isOpen: false)
                self?.runPendingSelection()
            }
        }
    }

    /// 訊息選單的「選擇」(#1524):長按位置在文字上就選那個字;在程式碼、表格等區塊上選整個區塊的文字。
    func requestSelectMessageText(at point: CGPoint) {
        pendingSelectionPoint = point
    }

    /// 選單結束後做一次待辦的選取。
    func runPendingSelection() {
        guard let point = pendingSelectionPoint else { return }
        pendingSelectionPoint = nil
        selectMessageText(at: point)
    }

    func dismissBlockSelection() {
        blockSelection?.removeFromSuperview()
        blockSelection = nil
    }

    func selectMessageText(at point: CGPoint) {
        guard let indexPath = collectionView.indexPathForItem(at: point), let cell = collectionView.cellForItem(at: indexPath) else { return }
        if let hit = collectionView.hitTest(point, with: nil) {
            var view: UIView? = hit
            while let current = view {
                if let text = current as? MarkdownSegmentTextView {
                    text.selectWord(at: text.convert(point, from: collectionView))
                    return
                }
                view = current.superview
            }
        }
        let anchors = Self.descendants(of: cell, ofType: BlockTextAnchorView.self)
        if let anchor = anchors.first(where: { $0.convert($0.bounds, to: collectionView).contains(point) }) {
            // 綁在區塊所在的 cell 內:跟著 cell 走,重用、套用內容、捲動時都移除。
            let frame = anchor.convert(anchor.bounds, to: cell.contentView)
            dismissBlockSelection()
            blockSelection = BlockSelectionOverlay.show(text: anchor.blockText, monospaced: anchor.usesMonospace, over: frame, in: cell.contentView, anchor: anchor)
        } else if let text = Self.descendants(of: cell, ofType: MarkdownSegmentTextView.self).first {
            // 按在訊息的空白處:選最近的文字。
            text.selectWord(at: text.convert(point, from: collectionView))
        }
    }

    private static func descendants<T: UIView>(of view: UIView, ofType: T.Type) -> [T] {
        var found: [T] = []
        for subview in view.subviews {
            if let match = subview as? T { found.append(match) }
            found += descendants(of: subview, ofType: T.self)
        }
        return found
    }

    private func menuChanged(isOpen: Bool) {
        guard let changedTo = menuTracker.menuDidChange(isOpen: isOpen) else { return }
        positioning.receive(.menu(isOpen: changedTo))
        guard !changedTo else { return }
        applyPendingContentIfSafe()
        schedulePositioning()
    }

    /// 訊息列的輔助使用動作(#1526):項目與順序和長按選單同一份(`menuEntries`);其他列沒有。
    private func messageActions(for rowContent: ChatListRowContent, in cell: ChatListCell) -> [UIAccessibilityCustomAction] {
        let messageItems: Set<ChatListMenuItem> = [.reply, .copyMessage, .selectMessage, .shareMessage]
        return menuEntries(rowContent).filter { messageItems.contains($0.item) }.map { entry in
            UIAccessibilityCustomAction(name: entry.item.presentation.title, image: UIImage(systemName: entry.item.presentation.symbolName)) { [weak self, weak cell] _ in
                guard let self, let cell else { return false }
                if entry.selectsText {
                    self.selectMessageText(at: self.collectionView.convert(CGPoint(x: cell.bounds.midX, y: cell.bounds.midY), from: cell))
                } else if let shareText = entry.shareText {
                    guard let indexPath = self.collectionView.indexPath(for: cell) else { return false }
                    self.presentShare(shareText, from: indexPath)
                } else {
                    entry.perform()
                }
                return true
            }
        }
    }

    private func presentShare(_ item: Any, from indexPath: IndexPath) {
        let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController, let cell = collectionView.cellForItem(at: indexPath) {
            popover.sourceView = cell
            popover.sourceRect = cell.bounds
        }
        present(sheet, animated: true)
    }

    // MARK: - 下拉重新整理、鍵盤、點擊

    /// 下拉重新整理(測試直接呼叫:沒有 app 宿主,控制項事件送不到)。
    func refresh() {
        guard let model else {
            collectionView.refreshControl?.endRefreshing()
            return
        }
        isReloading = true
        Task { [weak self] in
            await model.reload()
            self?.isReloading = false
            self?.collectionView.refreshControl?.endRefreshing()
        }
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        positioning.receive(.viewportChanged)
        positioning.receive(.keyboardAnimation(isRunning: true))
        isKeyboardAnimating = true
        keyboardSettleTask?.cancel()
        keyboardSettleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration + 0.05))
            guard !Task.isCancelled, let self else { return }
            self.positioning.receive(.keyboardAnimation(isRunning: false))
            self.isKeyboardAnimating = false
            self.applyPendingContentIfSafe()
            self.schedulePositioning()
        }
    }

    @objc private func dismissKeyboard() {
        // 訊息文字正在選取(長按、點兩下後放開手指,這個點擊同時辨識成功):文字元件是 first responder,
        // 收起鍵盤會把選取與編輯選單一起收掉(#830)。它不叫出鍵盤,不必收。
        guard !Self.hasReadingTextFirstResponder(in: collectionView) else { return }
        dismissKeyboardAction()
    }

    /// 收起鍵盤的動作(測試換成記錄呼叫的替身)。
    var dismissKeyboardAction: @MainActor () -> Void = KeyboardDismissal.dismiss

    /// 列表裡有沒有正在選取的訊息文字(唯讀的文字元件是 first responder)。
    static func hasReadingTextFirstResponder(in view: UIView) -> Bool {
        if let text = view as? UITextView, !text.isEditable, text.isFirstResponder { return true }
        return view.subviews.contains { hasReadingTextFirstResponder(in: $0) }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// 量過的列高,cell 與 controller 共用(都在主執行緒)。
@MainActor
final class ChatListHeightStore {
    private var cache = ChatListHeightCache()

    func configure(width: Double, category: String, defaultHeight: Double) {
        if cache.defaultHeight != defaultHeight {
            cache = ChatListHeightCache(defaultHeight: defaultHeight)
        }
        cache.configure(width: width, category: category)
    }

    func record(id: String, kind: String, height: Double) { cache.record(id: id, kind: kind, height: height) }
    func knownHeight(for id: String) -> Double? { cache.knownHeight(for: id) }
    func estimate(for id: String, kind: String) -> Double { cache.estimate(for: id, kind: kind) }
    func invalidate(_ ids: some Sequence<String>) { cache.invalidate(ids) }
    func prune(keeping ids: Set<String>) { cache.prune(keeping: ids) }
}

/// 聊天列表的 cell:列延伸到狀態列、導覽列與 home indicator 底下時,hosting 內容不依位置墊高(否則列高會隨捲動位置變);只保留左右。
final class ChatListCell: UICollectionViewCell {
    /// 卡頓記錄器的自適應計時(記錄器沒運作時 `isActive` 為 false,不計時)。
    var fitTimer: HitchFitTimer?
    var probe: ChatListSizingProbe?
    var heightStore: ChatListHeightStore?
    var rowID: String?
    var rowKind = "entry"
    /// 最近一次自適應給 layout 的高度(還沒量過是 nil);hosted view 回報的高度與它不同就是變高或變矮了。
    var lastFittedHeight: Double?
    var onHostedHeightChange: ((String) -> Void)?
    /// 訊息列的輔助使用動作(#1526);文字元件向它要。
    var messageActions: [UIAccessibilityCustomAction] = []

    /// SwiftUI 的 hosted view 回報目前高度。
    func hostedHeightReported(_ height: CGFloat) {
        guard let rowID, let fitted = lastFittedHeight, abs(Double(height) - fitted) > 1 else { return }
        onHostedHeightChange?(rowID)
    }

    /// 區塊選取(#1524)的失效條件只收在這裡:排版後區塊的位置或大小和選取當下記的不同,一律移除,不逐一列舉原因。
    override func layoutSubviews() {
        super.layoutSubviews()
        for overlay in contentView.subviews.compactMap({ $0 as? BlockSelectionOverlay }) where !overlay.isAligned(in: contentView) {
            overlay.removeFromSuperview()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        contentView.subviews.compactMap { $0 as? BlockSelectionOverlay }.forEach { $0.removeFromSuperview() }
    }

    override var safeAreaInsets: UIEdgeInsets {
        UIEdgeInsets(top: 0, left: super.safeAreaInsets.left, bottom: 0, right: super.safeAreaInsets.right)
    }

    /// 自適應只改高度:寬度固定為 layout 給的寬度(`required`),不讓長段文字以理想寬度撐出比畫面寬的列。
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as? UICollectionViewLayoutAttributes ?? layoutAttributes
        // 還沒顯示在列表上的 cell(排版為了估計高度先配置的):這一列量過、內容沒變就直接用,不再重量(一次約 3~10 ms)。
        // 已顯示的 cell 一律重量:展開、圖片載入等內部變化要量得到。
        if let rowID, let known = heightStore?.knownHeight(for: rowID), (superview as? UICollectionView)?.indexPath(for: self) == nil {
            attributes.size = CGSize(width: layoutAttributes.size.width, height: CGFloat(known))
            lastFittedHeight = known
            probe?.noteCacheHit()
            return attributes
        }
        let timer = fitTimer?.isActive == true ? fitTimer : nil
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            timer?.record(startNanoseconds: started)
        }
        let fitted = contentView.systemLayoutSizeFitting(
            CGSize(width: layoutAttributes.size.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        attributes.size = CGSize(width: layoutAttributes.size.width, height: fitted.height)
        lastFittedHeight = Double(fitted.height)
        if let rowID { heightStore?.record(id: rowID, kind: rowKind, height: Double(fitted.height)) }
        probe?.noteFit(
            milliseconds: Double(DispatchTime.now().uptimeNanoseconds &- started) / 1_000_000,
            heightChanged: abs(fitted.height - layoutAttributes.size.height) > 0.5)
        return attributes
    }
}
#endif
