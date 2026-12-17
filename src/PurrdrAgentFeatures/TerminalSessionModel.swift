import Foundation
import Observation
import PurrdrCore

/// 終端機畫面的連線狀態(Pane 終端機與登入 Shell 共用)。
public enum TerminalStatus: Equatable, Sendable {
    /// 畫面還沒回報格數，還不能開連線(開連線要帶格數)。
    case waitingForSize
    case connecting
    case connected
    /// 連線斷了或已掛斷，可以重新連線。
    case disconnected
    /// 已經有別的 client 在操作這個 Pane,要「接管」才能接上(只有 Pane 終端機)。
    case inUse
    /// 別的 client 接管走了(只有 Pane 終端機)。
    case takenOver
    /// 程式(Pane 裡的程式或登入 shell)結束了。
    case ended
    /// 開不起來，重試也不會成功;附上原因。
    case unavailable(String)
}

/// 終端機畫面(`TerminalSessionView`)需要的 model:Pane 終端機(`PaneTerminalModel`,herdr 的
/// `terminal session control`)與登入 Shell(`LoginShellModel`,SSH PTY)各自實作連線，畫面、按鍵列、字級共用。
@MainActor
public protocol TerminalSessionModel: AnyObject, Observable {
    var title: String { get }
    var status: TerminalStatus { get }
    var statusText: String { get }
    /// 橫幅說明。已連線時沒有。
    var bannerText: String? { get }
    /// 橫幅主句之外的原始資訊(例如主機回的 stderr):畫面收進預設收起的「Details」;沒有就 `nil`。
    var bannerDetails: String? { get }
    var canReconnect: Bool { get }
    var canTakeOver: Bool { get }
    /// 按鍵列與貼上是否可用(唯讀裝置的 Pane 終端機只能看)。
    var isInteractive: Bool { get }
    /// 鎖定中的黏著修飾鍵。
    var modifiers: TerminalModifiers { get }
    var fontSize: Double { get }
    /// 「預設大小」會回到的字級(沒有偏好時的字級):選單用它標出現在是不是預設。
    var defaultFontSize: Double { get }
    /// 一次性的提示(例如貼上太大)。
    var notice: DisplayedError? { get set }
    /// 單指垂直滑動交給遠端(`scroll`);`false` 時終端機模擬器自己捲 scrollback。
    var usesRemoteScroll: Bool { get }
    /// 有「把單指滑動送給主機」的手勢(Pane 終端機;是否生效看 `usesRemoteScroll`)。登入 Shell 一直在本機捲,沒有。
    var hasRemoteScrollGesture: Bool { get }
    /// 要求模擬器保留的本機 scrollback 行數(Pane 終端機對應主機保存的歷史上限);`nil` 用預設。
    var scrollbackLines: Int? { get }
    /// 登入 Shell 撞到上限時,主機上這支裝置還開著的 shell(#1071),讓使用者挑一個關掉;其他終端機是空的。
    var openShells: [LoginShellSummary] { get }
    /// 關掉 `openShells` 裡的一個,成功後自動重新連線。
    func closeOpenShell(id: String)
    /// 終端機模擬器看得到遠端程式的模式(登入 Shell 的 PTY);Pane 終端機經 herdr,看不到。
    var seesProgramModes: Bool { get }
    /// 主機回報的程式輸入模式(登入 Shell 經主機服務,#907);`nil` 是沒有(Pane 終端機、舊主機服務、SSH 的 PTY)。
    var reportedInputModes: LoginShellInputModes? { get }

    /// 接上終端機模擬器。之前暫存的輸出依序補畫。
    func attach(_ renderer: @escaping (Data) -> Void)
    /// 畫面依字級與邊界算出的格數。
    func viewDidResize(columns: Int, rows: Int)
    func reconnect()
    func takeOver()
    /// 掛斷(離開畫面、App 進背景或鎖定)。Pane 終端機會放開控制，讓電腦上的 Pane 還原成原尺寸(#357)。
    func hangUp()
    /// 回到畫面:Pane 終端機重新以手機的格數接上(只在是自己放開的時候);登入 Shell 不重連。
    func resume()
    /// 等放開控制送出(進背景時 App 要等它完成才能被系統凍結)。
    func released() async
    /// 可以手動關閉這個終端機(主機服務持有的登入 Shell:離開只是放開,要關掉得自己關)。
    var canCloseSession: Bool { get }
    /// 手動關閉:主機終止這個終端機。
    func closeSession()
    /// 鍵盤升降是否跟著改格數:登入 Shell 是;Pane 終端機不是(鍵盤只捲到游標，Pane 的尺寸不為鍵盤改變,#357)。
    var resizesWithKeyboard: Bool { get }
    /// 按鍵與貼上的次數(只增不減);畫面看到它變了就停掉放手後的慣性捲動。
    var inputSerial: Int { get }
    /// 終端機模擬器送出的鍵盤輸入。
    func type(_ data: Data)
    /// 一顆鍵(按鍵列或實體鍵盤);`modifiers` 是實體鍵盤按著的修飾鍵，與黏著修飾鍵合併。
    func press(_ key: TerminalKey, adding modifiers: TerminalModifiers, applicationCursor: Bool)
    func toggle(_ modifier: TerminalModifiers)
    /// 貼上;`bracketed` 是模擬器目前的 bracketed paste 模式(Pane 終端機一律包標記，由 herdr 決定)。
    func paste(_ text: String, bracketed: Bool)
    func scroll(_ direction: TerminalInput.ScrollDirection, rows: Int, column: Int, row: Int)
    /// 實體鍵盤的 Page Up／Down 交給遠端決定(Pane 終端機);登入 Shell 在本機捲，不經 model。
    func scrollPage(_ direction: TerminalInput.ScrollDirection, rows: Int)
    func setFontSize(_ size: Double)
    /// 清除字級偏好，回到跟隨系統文字大小的預設。
    func resetFontSize()
}

extension TerminalSessionModel {
    public var reportedInputModes: LoginShellInputModes? { nil }
    public func resume() {}
    public var hasRemoteScrollGesture: Bool { false }
    /// 本機 scrollback 的行數;`nil` 是模擬器預設。
    public var scrollbackLines: Int? { nil }
    public var openShells: [LoginShellSummary] { [] }
    public var bannerDetails: String? { nil }
    public func closeOpenShell(id: String) {}
    public func released() async {}
    public var canCloseSession: Bool { false }
    public func closeSession() {}
    public var resizesWithKeyboard: Bool { true }
    /// 登入 Shell 在本機捲動、沒有遠端慣性,不需要計數。
    public var inputSerial: Int { 0 }

    /// 按鍵列與貼上是否可用。
    public var isInteractive: Bool { status == .connected }

    /// 按鍵列的一顆鍵。
    public func press(_ key: TerminalKey) {
        press(key, adding: [])
    }

    /// 一顆鍵，方向鍵用 CSI 形式。
    public func press(_ key: TerminalKey, adding modifiers: TerminalModifiers) {
        press(key, adding: modifiers, applicationCursor: false)
    }

    /// 目前字級就是預設(選單在「預設大小」打勾)。
    public var isDefaultFontSize: Bool { fontSize == defaultFontSize }

    public func adjustFontSize(by delta: Double) {
        setFontSize(fontSize + delta)
    }
}

/// 字級範圍與預設:小於 8pt 讀不了;大於 28pt 直立 iPad 放不下 80 欄。
/// 預設取 `footnote` text style 的點數(#998,比 #918 的 `subheadline` 再小一級),但不超過 `default`:
/// 較大的系統文字大小下一屏看不到幾行,要更大時用捏合或「大小」選單調。
/// `default` 是系統預設字級下的 footnote 13pt,也是沒有 UIKit 時的備援。
/// 全形字(中文)固定佔兩格,格寬由字級決定,字級小一級中文看起來才不鬆(#998 量測:沒有額外字距)。
/// 已存的字級偏好(捏合或選單調過)是絕對值、照舊;只有沒存偏好(含按過「預設大小」)的人預設才變小。
public enum TerminalFontSize {
    public static let range: ClosedRange<Double> = 8...28
    public static let `default`: Double = 13

    package static func clamped(_ size: Double) -> Double {
        min(max(size, range.lowerBound), range.upperBound)
    }

    /// 沒有偏好時的字級:跟著系統的 footnote 點數,以 `default` 為上限。
    package static func systemDefault(footnote points: Double) -> Double {
        clamped(min(points, `default`))
    }
}

/// 終端機字級偏好的本機存放處:Pane 終端機與登入 Shell 共用;`nil` 表示沒有偏好(跟隨系統)。
@MainActor
public protocol TerminalFontSizeStore: AnyObject {
    func load() -> Double?
    func save(_ size: Double?)
}

/// 只在記憶體:測試用。
@MainActor
public final class InMemoryTerminalFontSizeStore: TerminalFontSizeStore {
    private var size: Double?

    public init(_ size: Double? = nil) {
        self.size = size
    }

    public func load() -> Double? { size }
    public func save(_ size: Double?) { self.size = size }
}

/// 存在 `UserDefaults`(只在這支裝置，不同步)。
@MainActor
public final class UserDefaultsTerminalFontSizeStore: TerminalFontSizeStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "terminalFontSize") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> Double? {
        defaults.object(forKey: key) as? Double
    }

    public func save(_ size: Double?) {
        if let size {
            defaults.set(size, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// 兩種終端機 model 共用的字級邏輯:偏好(每次從 store 讀)優先，沒有偏好就取 footnote 點數(上限 `TerminalFontSize.default`),
/// 一律夾在範圍內。
@MainActor
package struct TerminalFontSizing {
    private let store: any TerminalFontSizeStore
    private let systemFontSize: () -> Double

    package init(store: any TerminalFontSizeStore, systemFontSize: @escaping () -> Double) {
        self.store = store
        self.systemFontSize = systemFontSize
    }

    /// 沒有偏好時的字級(「預設大小」回到這裡)。
    package var defaultSize: Double {
        TerminalFontSize.systemDefault(footnote: systemFontSize())
    }

    package var current: Double {
        store.load().map(TerminalFontSize.clamped) ?? TerminalFontSize.systemDefault(footnote: systemFontSize())
    }

    package mutating func set(_ size: Double) {
        store.save(TerminalFontSize.clamped(size))
    }

    package mutating func reset() {
        store.save(nil)
    }
}

/// 只開 http／https 連結;其他 scheme 一律忽略。
public enum TerminalLinks {
    public static func openableURL(_ link: String) -> URL? {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }
}
