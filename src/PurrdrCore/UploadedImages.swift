import Foundation

/// Prompt 中的上傳圖片(行為規格 F6.5)。
///
/// 只負責**送出**:打的字 + 空一行 + 每張一行絕對路徑(只有圖片時就是路徑)。
/// 讀回對話紀錄時的圖片與檔案由主機的上傳清單(`UploadList`)給,app 不比對文字(spec #1401)。
public enum UploadedImages {
    /// 主機上的上傳資料夾名稱,在系統暫存目錄底下(Unix 之後接 `-<uid>`;名稱來自協定 schema 的 `x-upload-folder`,
    /// 主機服務寫到這裡)。
    public static let folder = HostServiceProtocol.uploadFolder
    /// 舊版的上傳資料夾(相對家目錄,不再寫入;歷史對話紀錄與取檔還認得,保留一個版本)。
    public static let legacyFolder = ".purrdr/uploads"
    static let extensions = ["jpg", "jpeg", "png", "heic", "webp"]

    /// 檔名的副檔名是不是圖片(對話紀錄會把這種上傳路徑當圖片;其他副檔名的檔案路徑留在文字裡)。
    public static func hasImageExtension(_ fileName: String) -> Bool {
        guard let dot = fileName.lastIndex(of: "."), dot != fileName.startIndex else { return false }
        return extensions.contains(fileName[fileName.index(after: dot)...].lowercased())
    }

    public static func prompt(text: String, paths: [String]) -> String {
        guard !paths.isEmpty else { return text }
        let joined = paths.joined(separator: "\n")
        return text.isEmpty ? joined : text + "\n\n" + joined
    }

    /// 暫存目錄底下的上傳資料夾名稱:`purrdr-uploads` 或 `purrdr-uploads-<uid>`。
    package static func isUploadFolderName<S: StringProtocol>(_ name: S) -> Bool {
        if name == folder { return true }
        let prefix = folder + "-"
        guard name.hasPrefix(prefix) else { return false }
        let uid = name.dropFirst(prefix.count)
        return !uid.isEmpty && uid.allSatisfy(\.isASCII) && uid.allSatisfy(\.isNumber)
    }
}
