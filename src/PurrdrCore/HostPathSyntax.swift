import Foundation

/// 主機回報的絕對路徑：POSIX 的 `/…`,或 Windows 的磁碟機路徑 `C:\…`(也接受 `C:/…`)。
/// 驗證規則不分主機(行為規格 §11.1「檔案路徑一律以 `/` 開頭驗證 → 依主機 OS 驗證」);UNC(`\\server\share`)不接受。
public enum HostPathSyntax {
    package static func isAbsolute(_ path: String) -> Bool {
        if path.hasPrefix("/") { return true }
        return isWindowsDrivePath(path)
    }

    /// `C:\…` 或 `C:/…`。
    package static func isWindowsDrivePath(_ path: String) -> Bool {
        let characters = Array(path.prefix(3))
        return characters.count == 3 && characters[0].isASCII && characters[0].isLetter && characters[1] == ":"
            && (characters[2] == "\\" || characters[2] == "/")
    }

    /// 以 `/` 與 `\`(Windows 路徑)分段。
    public static func components(_ path: String) -> [Substring] {
        isWindowsDrivePath(path) ? path.split(whereSeparator: { $0 == "/" || $0 == "\\" }) : path.split(separator: "/")
    }

    /// 最後一段(資料夾名稱等顯示用)。
    public static func lastComponent(_ path: String) -> Substring? { components(path).last }

    /// 這個路徑用的分隔字元:Windows 磁碟機路徑有 `\` 就用 `\`,其他用 `/`。
    public static func separator(of path: String) -> String {
        isWindowsDrivePath(path) && path.contains("\\") ? "\\" : "/"
    }

    /// 根目錄:`/`,或磁碟機根目錄 `C:\`／`C:/`。
    public static func isRoot(_ path: String) -> Bool {
        path == "/" || (isWindowsDrivePath(path) && path.count == 3)
    }

    /// 最後幾段，以路徑本身的分隔字元連接(列表副標的資料夾，例如 `Projects/ledger`、`Projects\ledger`)。
    /// 磁碟機代號(`C:`)不算一段。
    public static func trailingComponents(_ path: String, count: Int) -> String {
        var parts = components(path)
        if isWindowsDrivePath(path) { parts = Array(parts.dropFirst()) }
        return parts.suffix(count).joined(separator: separator(of: path))
    }

    /// 去掉結尾的一個分隔符號(`/` 或 `\`);只有 `/` 時保留(比對路徑、接相對路徑用)。
    public static func trimmingTrailingSeparator(_ path: String) -> String {
        path.count > 1 && (path.hasSuffix("/") || path.hasSuffix("\\")) ? String(path.dropLast()) : path
    }

    /// 兩個路徑是不是同一個資料夾:忽略結尾與 `\`／`/` 的差別;Windows 磁碟機路徑不分大小寫,POSIX 分。
    public static func isSameFolder(_ lhs: String, _ rhs: String) -> Bool {
        let lhsWindows = isWindowsDrivePath(lhs)
        guard lhsWindows == isWindowsDrivePath(rhs) else { return false }
        let left = components(lhs).map(String.init)
        let right = components(rhs).map(String.init)
        return lhsWindows ? left.map { $0.lowercased() } == right.map { $0.lowercased() } : left == right
    }

    /// 子項目的路徑(資料夾瀏覽打開子資料夾)。
    public static func appending(_ name: String, to path: String) -> String {
        let separator = separator(of: path)
        return path.hasSuffix(separator) ? path + name : path + separator + name
    }

    /// 上一層;根目錄沒有上一層(`nil`)。`C:\Users` 的上一層是 `C:\`,`/Users` 的是 `/`。
    public static func parent(of path: String) -> String? {
        guard !isRoot(path) else { return nil }
        let parts = components(path)
        if isWindowsDrivePath(path) {
            let separator = separator(of: path)
            guard let drive = parts.first else { return nil }
            return drive + separator + parts.dropFirst().dropLast().joined(separator: separator)
        }
        return "/" + parts.dropLast().joined(separator: "/")
    }

    /// 絕對路徑、沒有 `..` 段、沒有 NUL／CR／LF。
    static func isSafeAbsolute(_ path: String) -> Bool {
        isAbsolute(path) && !components(path).contains("..") && !path.contains { $0 == "\0" || $0 == "\r" || $0 == "\n" }
    }

    /// 絕對路徑，最後一段剛好是 `name`。
    package static func isAbsolute(_ path: String, endingWith name: String) -> Bool {
        isAbsolute(path) && !path.contains("\n") && lastComponent(path).map(String.init) == name
            && (path.hasSuffix("/" + name) || path.hasSuffix("\\" + name))
    }
}
