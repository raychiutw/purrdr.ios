import Testing

/// 系統 tint 是細線與文字用的深綠(使用者 2026-12-23,#1596);吃 tint 的填色要自己指定 App 綠,漏了淺色會變深。
/// iOS 上的實際顏色由 `SwitchTintTests` 量,那組 CI 不跑,所以接線在這裡守。
@Suite("填色不跟系統 tint 變深")
struct FillTintGuardTests {
    @Test("開關:appContainer 一併套 AppSwitchStyle")
    func switchesAreWired() throws {
        let surface = try #require(SourceScan.files(.design).first { $0.name == "SurfaceViews.swift" })
        #expect(surface.matches("modifier(ContainerModifier(container: container)).toggleStyle(AppSwitchStyle())").count == 1)
        let style = try #require(surface.declaration("struct", "AppSwitchStyle"))
        #expect(style.contains("tint(Token.switchOn.color)"))
    }

    @Test("底部分頁列的選取色是填色角色")
    func tabBarKeepsAppGreen() throws {
        #expect(try SourceScan.file("TopNavigationView.swift").matches(".tint(.palette(.tabSelected))").count == 1)
    }

    @Test("左滑的非紅色按鈕是填色:各自指定 AccentFillStyle", arguments: [
        ("WorkspaceActionsViews.swift", 1), ("ConnectionMethodsPage.swift", 1), ("FileTransferViews.swift", 1), ("PushDevicesSection.swift", 1),
    ])
    func swipeButtonsUseFillTint(file: String, count: Int) throws {
        let source = try SourceScan.file(file)
        #expect(source.matches(".tint(AccentFillStyle())").count == count)
        #expect(source.matches(".tint(AccentTintStyle())").isEmpty)
    }

    /// 選單裡的 Toggle 要是系統勾選項:自訂樣式在選單裡的行為沒有保證,所以明寫 `.automatic`。
    @Test("終端機「Aa」選單的 Toggle 用系統樣式")
    func menuTogglesStayAutomatic() throws {
        let menu = try #require(try SourceScan.file("PaneTerminalView.swift").declaration("struct", "FontSizeMenu"))
        #expect(menu.matches(".toggleStyle(.automatic)").count == 1)
    }
}
