import Foundation

/// 主機上舊版 app 留下的主題參考檔(`theme_reference.*`):只剩查詢與移除(清除規則見 `HostLeftoverCleanup`)。
public protocol HostThemeReferenceClearing: HostLeftoverClearing {}
