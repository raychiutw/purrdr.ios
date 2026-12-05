import Foundation

/// SSH 執行主機服務指令失敗(升級或換權杖之前就結束)。
public enum HostServiceBridgeError: Error, Equatable, Sendable {
    /// 主機上找不到主機服務(沒裝)。
    case notInstalled
    /// 主機服務太舊，不認得這個子命令。
    case updateRequired
    /// `ssh-pair` 在期限內沒有結果(沒有存任何權杖)。
    case pairingTimedOut
    /// 其他失敗：結束碼與 stderr 的開頭(給開發者看)。
    case failed(exitCode: Int32, message: String)
}
