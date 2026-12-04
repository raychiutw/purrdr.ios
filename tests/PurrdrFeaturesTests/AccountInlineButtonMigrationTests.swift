import Testing

/// 帳號、會員、付費牆畫面的頁內按鈕都改用共用修飾(#857、spec #848)。原始碼守門,prior art:`HostInlineButtonMigrationTests`。
@Suite("頁內按鈕遷移:帳號、付費牆、登入與加入")
struct AccountInlineButtonMigrationTests {
    static let migratedFiles = ["PlusView.swift", "PlusCardView.swift", "AccountEntryViews.swift"]

    static let bannedMarkers = [
        ".buttonStyle(.bordered)", ".buttonStyle(.borderedProminent)", ".buttonStyle(.glass)", ".buttonStyle(.glassProminent)",
        "filledProminentButtonStyle()", ".buttonBorderShape(", ".controlSize(",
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
        ("PlusView.swift", "primaryInlineButton()"),
        ("PlusView.swift", "secondaryInlineButton()"),
        ("PlusCardView.swift", "primaryInlineButton()"),
        ("PlusCardView.swift", "secondaryInlineButton()"),
        ("AccountEntryViews.swift", "primaryInlineButton()"),
        ("AccountEntryViews.swift", "secondaryInlineButton()"),
    ])
    func usesSharedModifier(name: String, marker: String) throws {
        #expect(try SourceScan.file(name).contains(marker), "\(name) 找不到 \(marker)")
    }
}
