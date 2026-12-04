import Testing

/// 主機相關畫面的頁內按鈕都改用共用修飾(#858、spec #848)。原始碼守門,prior art:`InlineButtonMigrationTests`。
@Suite("頁內按鈕遷移:主機相關畫面")
struct HostInlineButtonMigrationTests {
    static let migratedFiles = ["HostOverviewView.swift", "AddHostGuideView.swift", "HostEditorView.swift", "PairingCodeScanner.swift"]

    static let bannedMarkers = [
        ".buttonStyle(.bordered)", ".buttonStyle(.borderedProminent)", ".buttonStyle(.glass)", ".buttonStyle(.glassProminent)",
        "filledProminentButtonStyle()", "glassOrNeutralDisabledButtonStyle()", ".buttonBorderShape(", ".controlSize(",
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
        ("HostOverviewView.swift", "primaryInlineButton()"),
        ("HostOverviewView.swift", "secondaryInlineButton()"),
        ("AddHostGuideView.swift", "primaryInlineButton()"),
        ("AddHostGuideView.swift", "secondaryInlineButton()"),
        ("AddHostGuideView.swift", "secondaryInlineButton(size: .compact)"),
        ("HostEditorView.swift", "primaryInlineButton()"),
        ("PairingCodeScanner.swift", "secondaryInlineButton()"),
    ])
    func usesSharedModifier(name: String, marker: String) throws {
        #expect(try SourceScan.file(name).contains(marker), "\(name) 找不到 \(marker)")
    }
}
