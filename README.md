# Purrdr

在 iPhone 與 iPad 上，看、回覆、操作你電腦上由 [herdr](https://herdr.dev) 管理的 coding agent，也能直接開終端機進那台電腦。

Read, answer, and steer the coding agents herdr runs on your computer — from your iPhone or iPad.

## 主要功能

- 所有 Agent 一個列表:哪個在工作、哪個做完了、哪個在等你。
- 在聊天裡回答 Agent 的提問與權限確認，送 prompt、slash 指令與圖片。
- 需要時開一個完整的終端機。
- 直接連到你自己電腦上的主機服務(經 SSH 或 HTTPS),對話不經過我們的伺服器,也不另存對話副本。
- 還沒有主機?內建的 Demo 主機讓你先試每個畫面。
- Purrdr Plus(選用訂閱):Agent 需要你時推播通知，並在你的裝置之間同步主機清單。

## 安裝

需要 iOS 26 以上的 iPhone 或 iPad，電腦上要裝 herdr 0.9.5 以上。目前以 TestFlight 發行，App Store 上架準備中。

1. 在手機安裝 Purrdr。
2. 開啟 App，點「Add Host」，照畫面輸入電腦的位址並確認連線方式。
3. 連線方式二選一:
   - **SSH**(Tailscale SSH 或 OpenSSH):電腦要能 SSH 進去。
   - **HTTPS**:在電腦上安裝[主機服務](https://github.com/raychiutw/purrdr.host)，再用配對碼配對。

0.56.0 起每台主機都要有主機服務:加入 SSH 主機時，App 會請你同意後自動安裝。從舊版升級的步驟見[升級到 0.56.0](https://raychiutw.github.io/purrdr/host-service/#upgrade-0-56)。

## 更多資訊

- [完整說明與支援](https://raychiutw.github.io/purrdr/)
- [版本說明](CHANGELOG.md)(每個版本改了什麼)，也可在 [Releases](https://github.com/raychiutw/purrdr.ios/releases) 查看
- [隱私權政策](https://raychiutw.github.io/purrdr/privacy/)
- 主機服務與主機外掛:[raychiutw/purrdr.host](https://github.com/raychiutw/purrdr.host)

## 開發

開發流程與版號規則在 [AGENTS.md](AGENTS.md);詞彙在 [GLOSSARY.md](GLOSSARY.md),畫面規範在 [DESIGN.md](DESIGN.md),架構決策在 [docs/adr/](docs/adr/)。

需要 Xcode 27。

```bash
xcodebuild -downloadComponent MetalToolchain   # 一次性:SwiftTerm 的 Metal shader 需要
swift test                                     # package 全部測試
scripts/strings.sh sync                        # 把畫面新字串加進 String Catalog;check 只檢查
scripts/verify.sh                             # 依改動決定並執行該跑的檢查(--list 只列出;規則見該腳本檔頭)
```

命令列 `xcodebuild build`／`test` 要加 `-skipPackagePluginValidation`。iOS 專用測試的跑法在 `tests/PurrdrIOSTests/Package.swift`;CI 做的檢查在 `.github/workflows/ci.yml`。

### 測試

單元與整合測試用 Swift Testing,畫面流程用 XCUITest。不斷言真實經過時間、不測競態、測試本身不做多輪;完整規則在 `tests/PurrdrCoreTests/NoWallClockTimeLimitGuardTests.swift` 檔頭。

Purrdr 是獨立的 App，與 herdr、Anthropic、OpenAI、Tailscale 沒有隸屬關係。
