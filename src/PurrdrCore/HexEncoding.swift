import Foundation

extension Data {
    /// 小寫十六進位字串(中繼的房間 id、指紋與公鑰都用這個寫法)。
    package var lowercaseHex: String { map { String(format: "%02x", $0) }.joined() }
}
