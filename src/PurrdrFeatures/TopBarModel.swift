import Foundation

// 第一階頂列的邏輯層(#499、#615):不依賴 SwiftUI,可在 swift test 驗證。畫面在 `TopBarViews.swift`。

/// 一個 tab 的頂列內容規格:右側動作、有無主機範圍、有無搜尋。
public struct TopBarSpec: Equatable, Sendable {
    public enum Plus: Sendable { case newChat, upload, addHost }
    public enum Controls: Sendable { case pill, plusOnly, hostScopeOnly, none }

    public var plus: Plus?
    public var hasHostScope: Bool
    public var hasSearch: Bool
    /// 規格有「＋」,但內容可以依主機能力不給。
    public var plusIsOptional = false

    /// 右側控制項的形狀:兩者都有是長型膠囊,只有一個是單顆圓鈕。
    public var controls: Controls {
        switch (hasHostScope, plus != nil) {
        case (true, true): .pill
        case (false, true): .plusOnly
        case (true, false): .hostScopeOnly
        case (false, false): .none
        }
    }
}

extension TopLevelTab {
    /// 這個 tab 的頂列規格(設計稿最終定稿)。`plus` 決定控制項的形狀,內容端(`TopBarContent.plus`)提供對應的按鈕。
    public var topBar: TopBarSpec {
        switch self {
        case .chats: TopBarSpec(plus: .newChat, hasHostScope: true, hasSearch: true)
        // 沒有任何主機能新增 Bot 時不放「＋」(#1739)。
        case .bots: TopBarSpec(plus: .newChat, hasHostScope: true, hasSearch: true, plusIsOptional: true)
        case .files: TopBarSpec(plus: .upload, hasHostScope: true, hasSearch: true)
        case .traffic: TopBarSpec(plus: nil, hasHostScope: true, hasSearch: false)
        case .settings: TopBarSpec(plus: .addHost, hasHostScope: false, hasSearch: false)
        }
    }
}

/// 電腦圖示的主機範圍:篩選某台主機時右上角有小圓點。
public struct TopBarHostScope: Equatable, Sendable {
    public var filteredHostName: String?
    /// 檔案這類「這頁看哪一台」的選擇:永遠有一台,不是篩選,所以不畫小圓點、念「主機:名稱」。
    public var isSelection: Bool

    public init(filteredHostName: String?, isSelection: Bool = false) {
        self.filteredHostName = filteredHostName
        self.isSelection = isSelection
    }

    /// 這頁正在看某一台主機(檔案 tab)。
    public static func selected(hostName: String?) -> TopBarHostScope {
        TopBarHostScope(filteredHostName: hostName, isSelection: true)
    }

    /// 電腦圖示(各 tab);聊天 tab 改篩選圖示(無圓框),篩選中改主色(#1255、#1366)。
    public func symbolName(for tab: TopLevelTab) -> String {
        guard tab.chatListKind != nil else { return "desktopcomputer" }
        return "line.3.horizontal.decrease"
    }

    /// 聊天 tab 的篩選圖示在篩選中變主色(圖示本身沒有實心版本)。
    public func tintsSymbol(for tab: TopLevelTab) -> Bool { tab.chatListKind != nil && filteredHostName != nil }

    public var showsDot: Bool { !isSelection && filteredHostName != nil }

    /// 小圓點只給仍用電腦圖示的 tab(流量);聊天改用實心篩選圖示表示篩選中(#1255)。
    public func showsDot(for tab: TopLevelTab) -> Bool { tab.chatListKind == nil && showsDot }

    /// VoiceOver 念的主機範圍(小圓點只是視覺,名字放在這裡)。
    public var accessibilityLabel: String {
        if isSelection {
            if let filteredHostName { String(localized: "Host: \(filteredHostName)") } else { String(localized: "Host") }
        } else if let filteredHostName {
            String(localized: "Showing: \(filteredHostName)")
        } else {
            String(localized: "Showing: All Hosts")
        }
    }
}
