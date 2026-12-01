// PROTOTYPE #766(可丟,不進整合分支):捲動中用 UILabel、停下換 UITextView,會不會位移或跟手勢衝突。
// 啟動時帶環境變數 PURRDR_PROTOTYPE_766=label|textView|swap 換掉主畫面;量測寫在列表的 accessibilityValue,UI 測試讀出。
#if os(iOS)
import PurrdrCore
import SwiftUI
import UIKit

/// 原型的三種模式:只用 UILabel、只用 UITextView、捲動中 UILabel 停下換 UITextView。
public enum Prototype766Mode: String, CaseIterable, Sendable {
    case label
    case textView
    case swap

    public static let environmentKey = "PURRDR_PROTOTYPE_766"

    public init?(environment: [String: String]) {
        guard let raw = environment[Self.environmentKey], let mode = Prototype766Mode(rawValue: raw) else { return nil }
        self = mode
    }
}

/// 兩種文字元件共用的設定:`tuned` 把 UITextView 的內距歸零並明確指定斷行策略,`naive` 用系統預設。
struct Prototype766TextSettings: Sendable, Equatable, CustomStringConvertible {
    var zeroTextViewInsets: Bool
    var explicitLineBreakStrategy: Bool

    static let tuned = Prototype766TextSettings(zeroTextViewInsets: true, explicitLineBreakStrategy: true)
    static let naive = Prototype766TextSettings(zeroTextViewInsets: false, explicitLineBreakStrategy: false)

    var description: String { self == .tuned ? "tuned" : self == .naive ? "naive" : "custom" }
}

/// 測試語料:英文、中文全形標點、日韓、emoji、行內 code、粗體與連結混排(斷行與行高最容易不同的地方)。
enum Prototype766Corpus {
    static let templates: [String] = [
        "Row {n}. Plain English paragraph that wraps across several lines so line breaking matters at every width we test here.",
        "第 {n} 列。中文段落，含全形標點「引號」、頓號、句號。這一句話很長，用來測試不同寬度下斷行位置是否一致，以及行尾禁則（括號、逗號）的處理。",
        "Row {n} mixes 中文 and English, emoji 🐱🚀👩‍💻, inline `code_span(value: 42)` and a link https://example.com/docs for tapping.",
        "Row {n}. **Bold run** then normal, numbers 1,234,567.89, and a long URL https://example.com/a/very/long/path/that/may/break?query=1",
        "日本語の段落 {n}。句読点、括弧（かっこ）、長音ー、促音っ。한국어 문장도 섞어서 줄바꿈 규칙을 확인합니다.",
        "Row {n} — short.",
    ]

    static func plainTemplate(row: Int) -> String {
        templates[row % templates.count].replacingOccurrences(of: "{n}", with: String(row))
    }

    /// `**粗體**`、`` `code` `` 與 https 連結轉成屬性;字型跟隨 Dynamic Type 的 body。
    static func attributed(row: Int, traits: UITraitCollection?, color: UIColor, settings: Prototype766TextSettings) -> NSAttributedString {
        let bodyFont = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let boldFont = UIFont(descriptor: bodyFont.fontDescriptor.withSymbolicTraits(.traitBold) ?? bodyFont.fontDescriptor, size: bodyFont.pointSize)
        let codeFont = UIFont.monospacedSystemFont(ofSize: bodyFont.pointSize * 0.94, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        if settings.explicitLineBreakStrategy { paragraph.lineBreakStrategy = .standard }

        let result = NSMutableAttributedString()
        var isBold = false
        var isCode = false
        var pending = ""
        func flush() {
            guard !pending.isEmpty else { return }
            let font = isCode ? codeFont : isBold ? boldFont : bodyFont
            result.append(NSAttributedString(string: pending, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]))
            pending = ""
        }
        var characters = Substring(plainTemplate(row: row))
        while let first = characters.first {
            if characters.hasPrefix("**") {
                flush()
                isBold.toggle()
                characters = characters.dropFirst(2)
            } else if first == "`" {
                flush()
                isCode.toggle()
                characters = characters.dropFirst()
            } else {
                pending.append(first)
                characters = characters.dropFirst()
            }
        }
        flush()

        if let linkPattern = try? NSRegularExpression(pattern: "https://[^\\s]+") {
            let plain = result.string
            for match in linkPattern.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
                guard let range = Range(match.range, in: plain), let url = URL(string: String(plain[range])) else { continue }
                result.addAttributes([.link: url, .underlineStyle: NSUnderlineStyle.single.rawValue], range: match.range)
            }
        }
        return result
    }
}

/// 兩種文字元件的建立方式(app 與比對測試共用,才量得到同一件事)。
@MainActor
enum Prototype766TextViews {
    static func label(_ text: NSAttributedString) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.attributedText = text
        return label
    }

    /// 不可編輯、可選取、不自己捲動;用 TextKit 2(不碰 `layoutManager`,避免退回 TextKit 1)。
    static func textView(_ text: NSAttributedString, settings: Prototype766TextSettings) -> UITextView {
        let textView = UITextView(usingTextLayoutManager: true)
        configure(textView, settings: settings)
        textView.attributedText = text
        return textView
    }

    static func configure(_ textView: UITextView, settings: Prototype766TextSettings) {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.tintColor = .label
        if settings.zeroTextViewInsets {
            textView.textContainerInset = .zero
            textView.textContainer.lineFragmentPadding = 0
        }
    }
}

/// 同一段文字、同一寬度下 UILabel 與 UITextView 的高度差,以及畫出來的字在畫面上差幾個像素。
@MainActor
enum Prototype766LayoutComparison {
    struct Result: Sendable, CustomStringConvertible {
        var labelHeight: Double
        var textViewHeight: Double
        /// UITextView 的字相對 UILabel 往下(正)或往上(負)幾個像素(最佳對齊的位移)。
        var verticalShiftPixels: Int
        var horizontalShiftPixels: Int
        /// 不位移直接疊起來時,有墨水的像素裡不一樣的比例(斷行或字距不同時會很大)。
        var differingInkRatio: Double
        /// UITextView 有畫出東西(layer.render 抓不到 TextKit 2 的字時為 false,這時其他欄位不可信)。
        var textViewRendered: Bool

        var heightDelta: Double { textViewHeight - labelHeight }
        var matches: Bool {
            textViewRendered && abs(heightDelta) <= 0.5 && verticalShiftPixels == 0 && horizontalShiftPixels == 0 && differingInkRatio < 0.02
        }

        var description: String {
            String(
                format: "label=%.2f textView=%.2f delta=%.2f shiftY=%dpx shiftX=%dpx diffInk=%.3f rendered=%d", labelHeight, textViewHeight,
                heightDelta, verticalShiftPixels, horizontalShiftPixels, differingInkRatio, textViewRendered ? 1 : 0)
        }
    }

    static func compare(_ text: NSAttributedString, width: CGFloat, settings: Prototype766TextSettings, scale: CGFloat = 3) -> Result {
        let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
        let label = Prototype766TextViews.label(text)
        let labelHeight = label.sizeThatFits(fitting).height
        let textView = Prototype766TextViews.textView(text, settings: settings)
        let textViewHeight = textView.sizeThatFits(fitting).height
        label.frame = CGRect(x: 0, y: 0, width: width, height: labelHeight)
        textView.frame = CGRect(x: 0, y: 0, width: width, height: textViewHeight)
        label.layoutIfNeeded()
        textView.layoutIfNeeded()

        let canvas = CGSize(width: width, height: max(labelHeight, textViewHeight))
        let labelInk = InkMap(rendering: label, canvas: canvas, scale: scale)
        let textViewInk = InkMap(rendering: textView, canvas: canvas, scale: scale)
        return Result(
            labelHeight: Double(labelHeight), textViewHeight: Double(textViewHeight),
            verticalShiftPixels: bestShift(labelInk.rowProfile, textViewInk.rowProfile, limit: 30),
            horizontalShiftPixels: bestShift(labelInk.columnProfile, textViewInk.columnProfile, limit: 30),
            differingInkRatio: labelInk.differingRatio(against: textViewInk), textViewRendered: textViewInk.totalInk > 0)
    }

    /// 把 `moved` 往前後挪 `shift` 格時與 `reference` 的 L1 差最小的位移(平手取絕對值小的)。
    static func bestShift(_ reference: [Double], _ moved: [Double], limit: Int) -> Int {
        var best = (shift: 0, cost: Double.infinity)
        for shift in (-limit)...limit {
            var cost = 0.0
            for index in reference.indices {
                let movedIndex = index + shift
                let movedValue = moved.indices.contains(movedIndex) ? moved[movedIndex] : 0
                cost += abs(reference[index] - movedValue)
            }
            if cost < best.cost - 0.5 || (abs(cost - best.cost) <= 0.5 && abs(shift) < abs(best.shift)) { best = (shift, cost) }
        }
        return best.shift
    }

    /// 只看 alpha(墨水),不看顏色:連結顏色兩邊本來就可能不同。
    @MainActor
    struct InkMap {
        let width: Int
        let height: Int
        let alpha: [UInt8]

        init(rendering view: UIView, canvas: CGSize, scale: CGFloat) {
            let width = max(1, Int((canvas.width * scale).rounded(.up)))
            let height = max(1, Int((canvas.height * scale).rounded(.up)))
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            pixels.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: scale, y: -scale)
                view.layer.render(in: context)
            }
            self.width = width
            self.height = height
            alpha = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
        }

        var totalInk: Int { alpha.reduce(0) { $0 + Int($1) } }

        var rowProfile: [Double] {
            (0..<height).map { y in (0..<width).reduce(0.0) { $0 + Double(alpha[y * width + $1]) } / 255 }
        }

        var columnProfile: [Double] {
            (0..<width).map { x in (0..<height).reduce(0.0) { $0 + Double(alpha[$1 * width + x]) } / 255 }
        }

        func differingRatio(against other: InkMap) -> Double {
            guard other.width == width, other.height == height else { return 1 }
            var inked = 0
            var differing = 0
            for index in alpha.indices {
                let own = Int(alpha[index])
                let theirs = Int(other.alpha[index])
                guard max(own, theirs) > 64 else { continue }
                inked += 1
                if abs(own - theirs) > 64 { differing += 1 }
            }
            return inked == 0 ? 0 : Double(differing) / Double(inked)
        }
    }
}

/// 原型畫面(取代主畫面)。
public struct Prototype766Screen: UIViewControllerRepresentable {
    let mode: Prototype766Mode

    public init(mode: Prototype766Mode) {
        self.mode = mode
    }

    public func makeUIViewController(context: Context) -> Prototype766ViewController {
        Prototype766ViewController(mode: mode)
    }

    public func updateUIViewController(_ controller: Prototype766ViewController, context: Context) {}
}

@MainActor
public final class Prototype766ViewController: UIViewController, UICollectionViewDelegate {
    enum Presentation: String { case label, textView }

    static let rowCount = 240
    private let mode: Prototype766Mode
    private var presentation: Presentation
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Int>!
    private var displayLink: CADisplayLink?

    private var dragDriftTracker = DragDriftTracker()
    private var lastFrameTimestamp: CFTimeInterval?
    private var frameDurationsMilliseconds: [Double] = []
    private var hitchCount = 0
    private var hitchMilliseconds = 0.0
    private var scrollingSeconds = 0.0
    private var swapCount = 0
    private var swapDriftMax = 0.0
    private var swapHeightChanges = 0
    private var swapMillisecondsMax = 0.0
    private var lastLink = "none"
    private var lastMenu = "none"
    /// 手指按住讓減速中的列表停下的次數(快滑後立刻長按:按下那一刻還是 UILabel)。
    private var touchStops = 0
    private var wasDecelerating = false

    init(mode: Prototype766Mode) {
        self.mode = mode
        presentation = mode == .label ? .label : .textView
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(80)))
        let group = NSCollectionLayoutGroup.vertical(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(80)), subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 12
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: UICollectionViewCompositionalLayout(section: section))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.allowsSelection = false
        collectionView.delegate = self
        collectionView.accessibilityIdentifier = "proto766.list"
        collectionView.hidesTopEdgeEffect()
        view.addSubview(collectionView)

        let registration = UICollectionView.CellRegistration<Prototype766Cell, Int> { [weak self] cell, _, row in
            guard let self else { return }
            let text = Prototype766Corpus.attributed(row: row, traits: traitCollection, color: .label, settings: .tuned)
            cell.onLink = { [weak self] url in
                self?.lastLink = url.absoluteString
                self?.publishReport()
            }
            cell.onTextMenu = { [weak self] in
                self?.lastMenu = "text"
                self?.publishReport()
            }
            cell.configure(row: row, text: text, presentation: presentation)
        }
        dataSource = UICollectionViewDiffableDataSource<Int, Int>(collectionView: collectionView) { collectionView, indexPath, row in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: row)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems(Array(0..<Self.rowCount))
        dataSource.apply(snapshot, animatingDifferences: false)
        publishReport()
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let link = CADisplayLink(target: self, selector: #selector(frameTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        displayLink?.invalidate()
        displayLink = nil
    }

    // MARK: - 換手

    private var isScrolling: Bool { collectionView.isDragging || collectionView.isDecelerating }

    /// 只有 swap 模式換手;VoiceOver 開著時一律維持 UITextView(換掉焦點所在的 view 會讓焦點跳走)。
    private func setPresentation(_ newValue: Presentation) {
        guard mode == .swap, newValue != presentation else { return }
        if newValue == .label, UIAccessibility.isVoiceOverRunning { return }
        let started = CACurrentMediaTime()
        let anchorBefore = readingAnchor()
        let heightsBefore = visibleHeights()
        presentation = newValue
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) })
        dataSource.apply(snapshot, animatingDifferences: false)
        collectionView.layoutIfNeeded()
        let heightsAfter = visibleHeights()
        swapHeightChanges += heightsBefore.filter { row, height in heightsAfter[row].map { abs($0 - height) > 0.5 } ?? false }.count
        if let anchorBefore, let afterY = screenY(of: anchorBefore.row) {
            swapDriftMax = max(swapDriftMax, abs(afterY - anchorBefore.screenY))
        }
        swapCount += 1
        swapMillisecondsMax = max(swapMillisecondsMax, (CACurrentMediaTime() - started) * 1000)
        publishReport()
    }

    // MARK: - 量測

    private var visibleTop: Double { Double(collectionView.contentOffset.y + collectionView.adjustedContentInset.top) }

    /// 頂緣看得到的第一列(整列在可見範圍內)與它在畫面上的 y。
    private func readingAnchor() -> (row: Int, screenY: Double)? {
        let candidates = collectionView.indexPathsForVisibleItems.compactMap { indexPath -> (Int, CGRect)? in
            guard let row = dataSource.itemIdentifier(for: indexPath),
                  let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return nil }
            return (row, frame)
        }
        guard let first = candidates.filter({ Double($0.1.minY) >= visibleTop }).min(by: { $0.1.minY < $1.1.minY }) else { return nil }
        return (first.0, Double(first.1.minY - collectionView.contentOffset.y))
    }

    private func screenY(of row: Int) -> Double? {
        guard let indexPath = dataSource.indexPath(for: row), let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return nil }
        return Double(frame.minY - collectionView.contentOffset.y)
    }

    private func visibleHeights() -> [Int: Double] {
        var heights: [Int: Double] = [:]
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let row = dataSource.itemIdentifier(for: indexPath), let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { continue }
            heights[row] = Double(frame.height)
        }
        return heights
    }

    @objc private func frameTick(_ link: CADisplayLink) {
        if wasDecelerating, !collectionView.isDecelerating, collectionView.isTracking {
            touchStops += 1
            publishReport()
        }
        wasDecelerating = collectionView.isDecelerating
        if presentation == .label, !isScrolling, !collectionView.isTracking { setPresentation(.textView) }
        guard isScrolling else {
            lastFrameTimestamp = nil
            return
        }
        defer { lastFrameTimestamp = link.timestamp }
        guard let last = lastFrameTimestamp else { return }
        let expected = link.targetTimestamp - link.timestamp
        let delta = link.timestamp - last
        frameDurationsMilliseconds.append(delta * 1000)
        scrollingSeconds += delta
        if delta > expected * 1.5 {
            hitchCount += 1
            hitchMilliseconds += (delta - expected) * 1000
        }
    }

    private func percentile(_ fraction: Double) -> Double {
        let sorted = frameDurationsMilliseconds.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded(.up)))]
    }

    /// UI 測試讀 `proto766.list` 的 value(`key=value` 以空白分隔)。
    private func publishReport() {
        let hitchRatio = scrollingSeconds > 0 ? hitchMilliseconds / scrollingSeconds : 0
        collectionView.accessibilityValue = String(
            format: "mode=%@ presentation=%@ jumps=%d swaps=%d swapDriftMax=%.1f swapHeightChanges=%d swapMsMax=%.1f frames=%d p50=%.1f p99=%.1f hitches=%d hitchMsPerS=%.1f touchStops=%d lastLink=%@ lastMenu=%@",
            mode.rawValue, presentation.rawValue, dragDriftTracker.jumpCount, swapCount, swapDriftMax, swapHeightChanges, swapMillisecondsMax,
            frameDurationsMilliseconds.count, percentile(0.5), percentile(0.99), hitchCount, hitchRatio, touchStops, lastLink, lastMenu)
    }

    // MARK: - UIScrollViewDelegate

    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        setPresentation(.label)
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard collectionView.isTracking else { return }
        let offsetY = Double(collectionView.contentOffset.y)
        let maxOffset = Double(collectionView.contentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom)
        let anchor = readingAnchor()
        dragDriftTracker.observe(
            rowID: anchor.map { String($0.row) }, screenY: anchor?.screenY ?? 0,
            fingerTranslation: Double(collectionView.panGestureRecognizer.translation(in: view).y),
            isOverscrolled: offsetY < -Double(collectionView.adjustedContentInset.top) || offsetY > maxOffset)
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        dragDriftTracker.endDrag()
        publishReport()
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        publishReport()
    }

    // MARK: - 列的長按選單(與文字選取的長按競爭)

    public func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint)
        -> UIContextMenuConfiguration? {
        guard !indexPaths.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [UIAction(title: "Row Menu", image: UIImage(systemName: "ellipsis")) { _ in }])
        }
    }

    public func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration,
                               animator: (any UIContextMenuInteractionAnimating)?) {
        lastMenu = "row@\(presentation.rawValue)"
        publishReport()
    }
}

/// 一列:同一時間只放 UILabel 或 UITextView 其中一個,換手時拿掉一個、放上另一個(列高重新自適應)。
final class Prototype766Cell: UICollectionViewCell, UITextViewDelegate {
    var onLink: (URL) -> Void = { _ in }
    var onTextMenu: () -> Void = {}
    private let label = UILabel()
    private let textView = UITextView(usingTextLayoutManager: true)
    private var installed: UIView?
    private var text = NSAttributedString()
    private var labelText: NSAttributedString?
    private var textViewText: NSAttributedString?

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.numberOfLines = 0
        Prototype766TextViews.configure(textView, settings: .tuned)
        textView.delegate = self
        for view in [label, textView] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(row: Int, text: NSAttributedString, presentation: Prototype766ViewController.Presentation) {
        if !self.text.isEqual(to: text) {
            self.text = text
            labelText = nil
            textViewText = nil
        }
        label.accessibilityIdentifier = "proto766.row.\(row)"
        textView.accessibilityIdentifier = "proto766.row.\(row)"
        install(presentation == .label ? label : textView)
    }

    /// 文字只在換上那一刻才設定:捲動中不付 UITextView 排版的成本。
    private func install(_ view: UIView) {
        if view === label, labelText !== text {
            label.attributedText = text
            labelText = text
        }
        if view === textView, textViewText !== text {
            textView.attributedText = text
            textViewText = text
        }
        guard installed !== view else { return }
        installed?.removeFromSuperview()
        contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: contentView.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
        ])
        installed = view
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content else { return defaultAction }
        return UIAction { [weak self] _ in self?.onLink(url) }
    }

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        onTextMenu()
        return UIMenu(children: suggestedActions + [UIAction(title: "Copy as Markdown") { _ in }])
    }
}
#endif
