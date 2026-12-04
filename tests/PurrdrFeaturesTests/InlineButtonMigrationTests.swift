import Testing

/// 聊天、檔案、流量與其他畫面的頁內按鈕都改用共用修飾(#850、spec #848)。原始碼守門,prior art:`InlineButtonStyleTests`。
@Suite("頁內按鈕遷移:聊天、檔案、流量與其他畫面")
struct InlineButtonMigrationTests {
    /// 遷移範圍內、整個檔案都不該再自行指定按鈕形狀、控制尺寸或系統按鈕樣式的畫面。
    static let migratedFiles = [
        "AgentListView.swift", "AgentIntegrationViews.swift", "AppLockViews.swift", "ChangesView.swift",
        "CrashNoticeBanner.swift", "DataUsageView.swift", "FolderBrowserView.swift", "NewChatView.swift",
        "SecretCheckViews.swift", "TailscaleCheckView.swift", "WelcomeView.swift",
    ]

    static let bannedMarkers = [
        ".buttonStyle(.bordered)", ".buttonStyle(.borderedProminent)", ".buttonStyle(.glass)", ".buttonStyle(.glassProminent)",
        "filledProminentButtonStyle()", ".buttonBorderShape(", ".controlSize(.large)",
    ]

    @Test("範圍內畫面不再自行指定按鈕形狀、控制尺寸或 bordered／glass 樣式")
    func noHandWrittenButtonStyling() throws {
        for name in Self.migratedFiles {
            let file = try SourceScan.file(name)
            for marker in Self.bannedMarkers {
                #expect(!file.contains(marker), "\(name) 不要再寫 \(marker),改用 primaryInlineButton()／secondaryInlineButton() 等共用修飾")
            }
        }
    }

    @Test("每個畫面用對應的共用修飾", arguments: [
        ("AgentListView.swift", "primaryInlineButton()"),
        ("AgentIntegrationViews.swift", "primaryInlineButton()"),
        ("AgentIntegrationViews.swift", "secondaryInlineButton(size: .compact)"),
        ("AppLockViews.swift", "primaryInlineButton()"),
        ("ChangesView.swift", "primaryInlineButton()"),
        ("ComposerImageViews.swift", "primaryInlineButton()"),
        ("ConversationView.swift", "secondaryInlineButton(size: .compact)"),
        ("CrashNoticeBanner.swift", "secondaryInlineButton(size: .compact)"),
        ("DataUsageView.swift", "secondaryInlineButton(size: .compact)"),
        ("FolderBrowserView.swift", "primaryInlineButton()"),
        ("NewChatView.swift", "primaryInlineButton()"),
        ("SecretCheckViews.swift", "primaryInlineButton()"),
        ("SecretCheckViews.swift", "secondaryInlineButton()"),
        ("TailscaleCheckView.swift", "primaryInlineButton()"),
        ("TailscaleCheckView.swift", "secondaryInlineButton()"),
        ("WelcomeView.swift", "primaryInlineButton()"),
    ])
    func usesSharedModifier(name: String, marker: String) throws {
        #expect(try SourceScan.file(name).contains(marker), "\(name) 找不到 \(marker)")
    }

    @Test("聊天裡的拷貝鈕與附件選擇頁不再用系統 bordered／自訂填色")
    func chatAndAttachmentButtonsMigrated() throws {
        let conversation = try SourceScan.file("ConversationView.swift")
        #expect(!conversation.contains(".buttonStyle(.bordered)"))
        let images = try SourceScan.file("ComposerImageViews.swift")
        #expect(!images.contains("filledProminentButtonStyle()"))
    }
}
