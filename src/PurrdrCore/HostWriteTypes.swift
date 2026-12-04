// 舊版 app 經 SSH 寫入主機時的錯誤;寫入與還原都由主機服務做(#783、#869),方案用量畫面還會收到這些錯誤。
import Foundation

public enum HostWriteError: Error, Equatable {
    /// 使用者檔案不是一般檔案、讀不到或太大，不能安全地修改。
    case unusableFile(HostPath)
    /// 安裝紀錄壞了，無法得知原本的內容。
    case unreadableJournal(HostPath)
}
