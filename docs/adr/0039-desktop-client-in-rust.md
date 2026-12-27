# ADR-0039:桌面版用 Rust 另做一個 client,不沿用 Swift 核心

日期:2026-12-22
狀態:提議(動工前驗證通過後才改成已決定)。補充 [ADR-0006](0006-portable-swift-core-for-android.md),不改變 iOS 與 Android 的做法。

## 背景

要替現有的 Purrdr 手機使用者做桌面版,支援 macOS(Apple 晶片與 Intel)、Windows、Linux。桌面版是純 client:安裝它的電腦不需要主機服務、herdr 或 Agent,功能以手機 app 為準。

既有的可攜 Swift 核心在 Linux 連不上測試用的主機服務,Windows 沒有建置證據;SwiftUI 畫面也只能用在 Mac。主機服務則是 Rust,已經在三個平台上發行。研究見 [desktop-tech-stack.md](../research/desktop-tech-stack.md)。

## 決策

- 桌面版用 Rust 寫,放在新的 `purrdr.desktop` repo。協定型別與中繼的共用程式從主機服務抽成獨立 crate,留在 `purrdr.host`。
- iOS 的 Swift 核心維持原樣。兩份 client 以同一份協定 schema、共用案例與測試向量保持一致。
- 連線與狀態不依賴 UI 框架。畫面先試 GPUI;注音、長對話或終端機的驗證沒過,而且不是自己的程式能修的,就改用 Electron 加同一份 Rust 核心。
- 第一種連線方式是中繼,HTTPS 與 SSH 隨後。

## 考慮過但不採用

- **沿用 Swift 核心**:Windows 與 Linux 都要先補可攜性,而且畫面仍要另做。
- **只把現有 SwiftUI app 移到 Mac**:不涵蓋 Windows 與 Linux,Intel 也只涵蓋能跑 macOS 26 的機型。
- **Tauri 2**:在 macOS 與 Linux 依賴系統 WebKit,同類產品 Paseo 與 OpenCode 都已離開。
- **以 Sheprd 為基礎修改**:它以 herdr 與 SSH 為中心,與純 client、中繼優先不合;做法可以參考,片段可依 Apache-2.0 沿用並標註。

## 後果

- 同一套連線規則有 Swift 與 Rust 兩份實作,協定改動要兩邊跟上。
- 中繼握手的 client 端要用 Rust 新寫,屬安全關鍵程式。
- GPUI 還沒到 1.0,升級可能要改程式,所以只讓畫面那一層依賴它。
