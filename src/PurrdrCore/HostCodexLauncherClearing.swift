import Foundation

/// 主機上舊版 app 裝的 Codex 啟動器(`codex_launcher.*`):app 已移除這項功能,只剩查詢與移除(清除規則見 `HostLeftoverCleanup`)。
public protocol HostCodexLauncherClearing: HostLeftoverClearing {}
