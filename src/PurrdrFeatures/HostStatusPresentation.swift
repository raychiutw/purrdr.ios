import Foundation
import PurrdrCore

/// 主機頁最上面的狀態區塊(#1492):只有燈號與狀態名稱,沒有副標題、備援說明、按鈕與診斷。
/// 補救動作在連線方式頁(`ConnectionAttention`)與「ADE」列。
struct HostStatusPresentation: Equatable {
    enum Indicator: Equatable {
        /// 線上、唯讀、範例:一顆主色圓點。
        case accent
        /// 連線中。
        case progress
        /// 有問題:離線、需要配對、需要重新確認。
        case problem
        /// 連得上,還有事要做:herdr 沒裝、沒啟動或太舊。
        case todo
    }

    var indicator: Indicator
    var title: String

    /// 主機頁與主機清單列共用的入口(#1497):線上而且正在備援中,名稱是「線上 · 備援中」(只有這個詞組,說明與「切回」在連線方式頁)。
    /// 連線中、離線等其他狀態不加(手動指定非第一組不算備援)。
    init(_ overview: HostOverview) {
        self.init(overview.status)
        if case .herdrNotReady(let reason) = overview.status { title = overview.ades.nextStep.connectedTitle(reason) }
        guard overview.failoverNote?.kind == .failedOver else { return }
        switch overview.status {
        case .online: title = String(localized: "Online · Failed Over")
        // 唯讀且備援中(使用者決定):兩個資訊都留著,大字級可折行。
        case .readOnly: title = String(localized: "Online · Failed Over · View Only")
        default: break
        }
    }

    private init(_ status: HostOverview.Status) {
        switch status {
        case .demo:
            indicator = .accent
            title = String(localized: "Demo Host")
        case .connecting:
            indicator = .progress
            title = String(localized: "Connecting…")
        case .online:
            indicator = .accent
            title = String(localized: "Online")
        case .readOnly:
            indicator = .accent
            title = String(localized: "Online · View Only")
        case .offline:
            indicator = .problem
            title = String(localized: "Can’t Reach This Host")
        case .needsPairing:
            indicator = .problem
            title = String(localized: "Not Paired on This Device")
        case .needsReconfirmation:
            indicator = .problem
            title = String(localized: "Check This Host Again")
        case .herdrNotReady(let reason):
            indicator = .todo
            title = reason.connectedTitle
        case .herdrTooOld(let version):
            indicator = .todo
            title = String(localized: "herdr \(version) Is Too Old")
        }
    }
}

/// 連線方式頁最上面要處理的事(#1492):從主機頁的狀態區塊搬來的補救動作。
/// 沒有要處理的事(線上、連線中、唯讀、範例、herdr 太舊〔在「ADE」列〕)時 `nil`。
struct ConnectionAttention: Equatable {
    enum Action: Equatable {
        /// 這支裝置還沒有裝置權杖:輸入配對碼。
        case enterPairingCode
        /// 主機同步改了位址或 host key:重新確認前不連線。
        case checkHost
    }

    var action: Action?
    /// 離線:顯示預設收起的「找出原因」。
    var showsDiagnosis: Bool
    /// 備援說明與「切回 X」(沒開自動備援或沒有可說的是 `nil`)。
    var failover: HostOverview.FailoverNote?

    var isEmpty: Bool { action == nil && !showsDiagnosis && failover == nil }

    init(_ overview: HostOverview) {
        switch overview.status {
        case .needsPairing: action = .enterPairingCode
        case .needsReconfirmation: action = .checkHost
        default: action = nil
        }
        showsDiagnosis = overview.offlineDiagnosis != nil
        failover = overview.failoverNote
    }
}

extension HostOverview {
    /// 主機上看得到的、與工具有關的狀態。讀不到主機時不拿舊的來源出來。
    package var adeLink: HostADEs.Link {
        var unreadiness = herdrUnreadiness
        var version = herdrVersion
        if case .herdrNotReady(let reason) = status { unreadiness = reason }
        if case .herdrTooOld(let found) = status { version = found }
        return HostADEs.Link(herdrUnreadiness: unreadiness, herdrVersion: version, sources: sourcesAreCurrent ? sources : [])
    }

    /// 這台主機的工具清單:畫面一律讀它。
    package var ades: HostADEs { HostADEs(reported: reportedADEs, link: adeLink) }

    /// `ades` 是不是現在的狀態:離線、連線中,或最近一次重讀失敗時手上的是舊的,不能拿來擋人。
    package var adesAreCurrent: Bool { adesAreKnown && sourcesAreCurrent && !adeReadFailed }

    /// 主機頁「連線方式」列要不要加提示標記(#1492):需要配對、需要重新確認、離線(補救在連線方式頁)。
    package var connectionNeedsAttention: Bool {
        switch status {
        case .needsPairing, .needsReconfirmation, .offline: true
        case .demo, .connecting, .online, .readOnly, .herdrTooOld, .herdrNotReady: false
        }
    }

    /// herdr 還沒準備好:「ADE」列點進去安裝或啟動(#1580)。
    package var needsHerdrSetup: Bool {
        if case .herdrNotReady = status { true } else { false }
    }

    /// herdr 太舊:「ADE」列照樣顯示且可點,進去是更新 herdr。
    package var herdrNeedsUpdate: Bool {
        sourcesAreCurrent && ades.purrdrManaged?.needsUpdate == true
    }
}
