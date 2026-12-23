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

    // MARK: 色票清單以外的顏色(#1564 併進色票或改名)
    case secondaryText = "secondary-text"
    case destructiveText = "destructive-text"
    case accentTint = "accent-tint"
    case brandSolid = "brand-solid"
    case dataUsageWifi = "data-usage-wifi"
    case dataUsageCellular = "data-usage-cellular"
    case usageTrack = "usage-track"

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

    // MARK: 小工具與即時動態的舊頭像底色(編號同 `avatar-1…6`;#1564 改用 `avatar-*` 後刪除)
    case widgetAvatar1 = "widget-avatar-1"
    case widgetAvatar2 = "widget-avatar-2"
    case widgetAvatar3 = "widget-avatar-3"
    case widgetAvatar4 = "widget-avatar-4"
    case widgetAvatar5 = "widget-avatar-5"
    case widgetAvatar6 = "widget-avatar-6"
}
