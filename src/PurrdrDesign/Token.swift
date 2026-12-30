/// 一個顏色的用途,決定對比門檻。
enum ColorRole: Sendable {
    /// 底色與填色,本身不是前景。
    case surface
    /// 分隔線、引用線等純裝飾,沒有對比門檻。
    case decorative
    /// 字:≥ 4.5:1。
    case text
    /// 圖示與狀態點:≥ 3:1。
    case graphic
    /// 上面放白字的填色。
    case whiteTextFill
}

/// 表格用到的系統語意色。
enum SystemColor: Sendable {
    case systemGroupedBackground, systemBackground, secondarySystemGroupedBackground, separator, label, secondaryLabel
    case orange, tertiaryFill, systemGray, systemGray2, systemGray3, systemGray4, tertiarySystemGroupedBackground
}

/// App 的每一個顏色一個名稱;資料全在 `Token.spec`(`TokenTable.swift`)。
/// 加一個 case 沒寫它的 `TokenSpec` 就編不過(窮舉 `switch`)。
enum Token: String, CaseIterable, Sendable {
    // MARK: 色票(#1556)
    case page
    case surfaceChat = "surface-chat"
    case surfaceCard = "surface-card"
    case surfaceField = "surface-field"
    case surfaceList = "surface-list"
    case surfaceSelected = "surface-selected"
    case surfaceInset = "surface-inset"
    case surfaceRaised = "surface-raised"
    case separator
    case ink
    case inkSecondary = "ink-secondary"
    case accent
    case onAccent = "on-accent"
    case accentText = "accent-text"
    case bubbleUser = "bubble-user"
    case onBubbleUser = "on-bubble-user"
    case bubbleAgent = "bubble-agent"
    case onBubbleAgent = "on-bubble-agent"
    case statusWorking = "status-working"
    case statusNeedsYou = "status-needs-you"
    case statusIdle = "status-idle"
    case destructive
    case usageAmple = "usage-ample"
    case usageLow = "usage-low"
    case usageDepleted = "usage-depleted"
    case badge
    case disabledFill = "disabled-fill"
    case quoteBar = "quote-bar"
    case avatar1 = "avatar-1"
    case avatar2 = "avatar-2"
    case avatar3 = "avatar-3"
    case avatar4 = "avatar-4"
    case avatar5 = "avatar-5"
    case avatar6 = "avatar-6"

    // MARK: 色票收尾(#1564)
    case switchOn = "switch-on"
    case tabSelected = "tab-selected"
    case dataUsageWifi = "data-usage-wifi"
    case dataUsageCellular = "data-usage-cellular"
    case dataUsageOther = "data-usage-other"
    case usageTrack = "usage-track"
    case accentWash = "accent-wash"
    case accentWashStrong = "accent-wash-strong"
    case searchHighlight = "search-highlight"
    case needsYouWash = "needs-you-wash"
    case pressedWash = "pressed-wash"
    case usageTrackInk = "usage-track-ink"
    case mediaBackdrop = "media-backdrop"
    case onMedia = "on-media"
    case onMediaSecondary = "on-media-secondary"
    case onMediaCaption = "on-media-caption"
    case onMediaDim = "on-media-dim"
    case photoMark = "photo-mark"
    case paper
    case onFill = "on-fill"
    case avatarDotRing = "avatar-dot-ring"
    case swipeNeutral = "swipe-neutral"
    case terminalKey = "terminal-key"
    case terminalKeyPressed = "terminal-key-pressed"
    case terminalKeyLocked = "terminal-key-locked"
    case terminalKeyLockedPressed = "terminal-key-locked-pressed"
    case terminalKeyInkDimmed = "terminal-key-ink-dimmed"

    // MARK: 程式碼上色(#769)
    case syntaxKeyword = "syntax-keyword"
    case syntaxString = "syntax-string"
    case syntaxComment = "syntax-comment"
    case syntaxNumber = "syntax-number"
    case syntaxType = "syntax-type"
    case syntaxFunction = "syntax-function"
    case syntaxAttribute = "syntax-attribute"
    case syntaxMeta = "syntax-meta"
    case syntaxLiteral = "syntax-literal"
    case syntaxVariable = "syntax-variable"
    case syntaxBuiltIn = "syntax-built-in"

    // MARK: 桌面版 macOS 27 樣式(#1711;經匯出檔給 purrdr.desktop,iOS 畫面不用)
    case inkPlaceholder = "ink-placeholder"
    case capsuleWash = "capsule-wash"
    case destructiveWash = "destructive-wash"

    // MARK: 桌面版的檔案差異(#1730;經匯出檔給 purrdr.desktop,iOS 畫面不用)
    case diffAddedWash = "diff-added-wash"
    case diffRemovedWash = "diff-removed-wash"

}
