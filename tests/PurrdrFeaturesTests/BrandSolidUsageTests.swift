import Foundation
import Testing
@testable import PurrdrDesign

/// 圖示與實心按鈕統一用 `brandSolid`(#1376):取自 `BrandColor.dark`(#6DB19A)、淺深色模式固定不變。
/// 實心鈕 = brandSolid 底加 `on-accent` 符號(#1557:淺色黑、深色白);清單列前圖示 = brandSolid。原始碼守門,prior art:`IconColorUsageTests`。
@Suite("品牌固定綠 brandSolid")
struct BrandSolidUsageTests {
    @Test("brandSolid 取自 BrandColor.dark,不隨外觀變、不是 AccentColor")
    func singleSource() throws {
        // 舊寫法,等 #1564 的畫面改完就刪。
        let file = try SourceScan.file("AccessibleColors.swift")
        #expect(file.contains(#"static var brandSolid: Color { Color(ContrastPalette(named: "brand-solid").light) }"#), "唯一來源是色票表格的 brand-solid,不隨外觀變")
        let shade = try #require(Token.brandSolid.shade)
        #expect([shade.light, shade.dark, shade.lightHighContrast, shade.darkHighContrast].allSatisfy { $0 == BrandColor.dark }, "四種外觀都是 BrandColor.dark")
    }

    @Test("brandSolid 實心按鈕:底是色票 accent、符號是 on-accent,停用用中性樣式")
    func solidStyle() throws {
        let file = try SourceScan.file("BrandSolid.swift")
        let style = try #require(file.declaration("struct", "BrandSolidButtonModifier"), "找不到 BrandSolidButtonModifier")
        #expect(style.contains(".tint(.palette(.accent))"), "底與符號同一對 token,不再用固定綠")
        #expect(style.contains(".foregroundStyle(.palette(.onAccent))"))
        #expect(style.contains("DisabledProminentButtonStyle()"), "停用維持中性外觀")
    }

    @Test("右上確認 ✓、右上 ＋、送出鈕、停止鈕、面板確認都用 brandSolidButtonStyle")
    func solidButtonsShareStyle() throws {
        let confirm = try #require(try SourceScan.file("SheetCloseToolbar.swift").declaration("struct", "ModalConfirmToolbar"))
        #expect(confirm.contains("brandSolidButtonStyle()"))
        let plus = try #require(try SourceScan.file("TopBarViews.swift").declaration("struct", "TopBarPlusButton"))
        #expect(plus.contains("brandSolidButtonStyle(isCircle: true)"))
        let composer = try SourceScan.file("ComposerView.swift")
        for name in ["ComposerSendButton", "ComposerStopButton"] {
            let body = try #require(composer.declaration("struct", name), "找不到 \(name)")
            #expect(body.contains("brandSolidButtonStyle()"), "\(name)")
            #expect(!body.contains("filledProminentButtonStyle()"), "\(name) 不再用主色填色")
        }
        let send = try #require(composer.declaration("struct", "ComposerSendButton"))
        #expect(send.contains(".tint(.palette(.onAccent))"), "送出中的轉圈跟符號同色")
    }

    @Test("實心鈕的 label 自己帶 on-accent:系統工具列與 prominent 樣式會蓋掉按鈕外層的 foregroundStyle(實測符號仍是白色)")
    func labelsCarryOnAccent() throws {
        let modifier = try #require(try SourceScan.file("BrandSolid.swift").declaration("struct", "BrandSolidLabelModifier"))
        #expect(modifier.contains("content.foregroundStyle(.palette(.onAccent))"))
        #expect(modifier.contains("isEnabled"), "停用時不蓋掉中性停用外觀")
        let composer = try SourceScan.file("ComposerView.swift")
        let send = try #require(composer.declaration("struct", "ComposerSendButton"))
        #expect(send.count(".brandSolidLabel()") == 1)
        #expect(try #require(composer.declaration("struct", "ComposerStopButton")).count(".brandSolidLabel()") == 1)
        let confirm = try #require(try SourceScan.file("SheetCloseToolbar.swift").declaration("struct", "ModalConfirmToolbar"))
        #expect(confirm.count(".brandSolidLabel()") == 1)
        let plus = try #require(try SourceScan.file("TopBarViews.swift").declaration("struct", "TopBarPlusButton"))
        #expect(plus.count(".brandSolidLabel()") == 1)
    }

    @Test("清單列前圖示同一條規則(ListIconTint):動作列與清單共用 label style;檔案頁資料夾仍是 brandSolid")
    func listIconsAreBrandSolid() throws {
        let action = try #require(try SourceScan.file("ListActionStyle.swift").declaration("struct", "ListActionLabelStyle"))
        #expect(action.contains("configuration.icon.foregroundStyle(ListIconTint())"))
        let tint = try #require(try SourceScan.file("ListActionStyle.swift").declaration("struct", "ListIconTint"))
        #expect(tint.contains("environment.colorScheme == .dark ? PaletteToken.accentText.color : PaletteToken.accent.color"),
                "深色增加對比是 #C6E1D8,其他外觀都是 App 綠")
        let icon = try #require(try SourceScan.file("IconMonochrome.swift").declaration("struct", "BrandIconLabelStyle"))
        #expect(icon.contains("configuration.icon.foregroundStyle(ListIconTint())"))
        let surface = try SourceScan.file("AppSurface.swift")
        for name in ["appGroupedList", "appSheetList"] {
            let body = try #require(surface.declaration("func", name))
            #expect(body.contains(".labelStyle(.brandIcon)"), "\(name)")
        }
        let folder = try SourceScan.file("FolderBrowserView.swift")
        #expect(folder.contains("entry.kind == .folder ? AnyShapeStyle(Color.brandSolid)"), "資料夾圖示")
        let method = try #require(try SourceScan.file("ConnectionMethodsPage.swift").declaration("struct", "ConnectionRowLabel"))
        #expect(!method.contains("Image(systemName: row.method"), "連線方式列沒有種類圖示(#1417);「目前使用」勾選維持次要色")
    }

    @Test("破壞性動作圖示維持紅色,不被清單圖示色蓋掉")
    func destructiveStaysRed() throws {
        let style = try #require(try SourceScan.file("ListActionStyle.swift").declaration("struct", "DestructiveListActionLabelStyle"))
        #expect(style.contains("configuration.icon.foregroundStyle(.palette(.destructive))"))
    }

    @Test("停用的工具列 ＋ 保持圓形(中性灰圓底),不變成有內距的膠囊(#1376 審查)")
    func disabledPlusStaysCircle() throws {
        let file = try SourceScan.file("BrandSolid.swift")
        let modifier = try #require(file.declaration("struct", "BrandSolidButtonModifier"))
        #expect(modifier.contains("NeutralDisabledCircleButtonStyle()"), "圓形停用樣式")
        #expect(file.contains("struct NeutralDisabledCircleButtonStyle"))
        let plus = try #require(try SourceScan.file("TopBarViews.swift").declaration("struct", "TopBarPlusButton"))
        #expect(plus.contains("brandSolidButtonStyle(isCircle: true)"))
    }

    @Test("清單圖示色只是預設:Label 自己指定顏色(狀態、警告)時保留,label style 讀 keepsLabelIconColor")
    func labelKeepsOwnColor() throws {
        let icon = try #require(try SourceScan.file("IconMonochrome.swift").declaration("struct", "BrandIconLabelStyle"))
        #expect(icon.contains("keepsLabelIconColor"), "label style 要尊重 Label 自己的顏色")
        var violations: [String] = []
        var scanned = 0
        for file in SourceScan.files(.features) {
            for match in file.matches("Label(") {
                let chain = file.all.modifierChain(after: match)
                guard chain.contains(".foregroundStyle(") || chain.contains(".foregroundColor(") else { continue }
                scanned += 1
                if !chain.contains("keepsIconColor()") { violations.append(match.location) }
            }
        }
        #expect(scanned >= 5, "掃描器找不到指定顏色的 Label(掃描規則壞了?)")
        #expect(violations.isEmpty, "自己指定顏色的 Label 要加 .keepsIconColor():\n\(violations.joined(separator: "\n"))")
    }

    @Test("全部 ContentUnavailableView(空狀態、錯誤、搜尋無結果)維持系統灰:不吃清單的品牌綠 label style")
    func emptyStatesStaySystemGray() throws {
        #expect(try SourceScan.file("IconMonochrome.swift").contains("func emptyStateLabels()"), "找不到 emptyStateLabels()")
        var violations: [String] = []
        var scanned = 0
        for file in SourceScan.files(.features) {
            let tokens = file.all.tokens
            let starts = file.matches("ContentUnavailableView").map(\.range.lowerBound)
            for (index, start) in starts.enumerated() {
                // 從這個呼叫到下一個 ContentUnavailableView(或最多 600 個 token)之間,要出現 .emptyStateLabels()
                // (多個具名尾隨閉包的呼叫,修飾鏈掃描器接不到,所以用區間判斷)。
                let end = min(tokens.count, index + 1 < starts.count ? starts[index + 1] : start + 600, start + 600)
                let text = tokens[start ..< end].map(\.text).joined()
                scanned += 1
                if !(text.contains(".emptyStateLabels()") || text.contains(".labelStyle(.automatic)")) {
                    violations.append("\(file.name):\(tokens[start].line)")
                }
            }
        }
        #expect(scanned >= 30, "掃描器找不到 ContentUnavailableView(掃描規則壞了?)")
        #expect(violations.isEmpty, "空狀態要接 .emptyStateLabels():\n\(violations.joined(separator: "\n"))")
    }
}
