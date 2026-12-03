import Foundation
import Testing

/// Privacy manifest 的 required reason API 宣告守門:`src/` 用到這些 API 的程式,
/// app 與 Notification Service Extension 的 `PrivacyInfo.xcprivacy` 必須有對應類別與理由碼。
/// 新增用到這類 API 的程式時,要同步宣告(並更新這裡的 token 清單)。
@Suite("Privacy Manifest 的 required reason API")
struct PrivacyManifestTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static let bootTime = "NSPrivacyAccessedAPICategorySystemBootTime"
    private static let timestamp = "NSPrivacyAccessedAPICategoryFileTimestamp"
    private static let defaults = "NSPrivacyAccessedAPICategoryUserDefaults"

    /// 類別 → 用到時命中的 token(pattern 以 SourceScan 的 token 比對)。
    private static let triggers: [(category: String, patterns: [String])] = [
        (bootTime, ["systemUptime", "uptimeNanoseconds", "mach_absolute_time"]),
        (timestamp, ["contentModificationDateKey", "contentModificationDate", "creationDateKey",
                     ".modificationDate", "attributesOfItem", "fileModificationDate", "getattrlist"]),
        (defaults, ["UserDefaults"]),
    ]

    private static func declared(_ relativePath: String) throws -> [String: Set<String>] {
        let data = try Data(contentsOf: root.appending(path: relativePath))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let types = plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []
        var result: [String: Set<String>] = [:]
        for entry in types {
            let name = entry["NSPrivacyAccessedAPIType"] as? String ?? ""
            result[name, default: []].formUnion(entry["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? [])
        }
        return result
    }

    private static func used(in folder: String) -> Set<String> {
        let files = SourceScan.files(in: root.appending(path: folder))
        return Set(triggers.filter { !SourceScan.find($0.patterns, in: files).isEmpty }.map(\.category))
    }

    @Test("app:src/ 用到的 required reason API 類別都在 app 的 manifest 宣告")
    func appDeclaresUsedCategories() throws {
        let used = Self.used(in: "src")
        #expect(used.count == Self.triggers.count, "掃描失敗或有類別不再使用,請確認 token 清單:\(used)")
        let declared = try Self.declared("src/App/Purrdr/PrivacyInfo.xcprivacy")
        for category in used {
            #expect(declared[category]?.isEmpty == false, "src/ 用到 \(category) 但 app 的 PrivacyInfo.xcprivacy 沒宣告")
        }
        #expect(declared[Self.bootTime]?.contains("35F9.1") == true)
        #expect(declared[Self.timestamp]?.contains("C617.1") == true)
        #expect(declared[Self.defaults]?.isSuperset(of: ["CA92.1", "1C8F.1"]) == true)
    }

    @Test("Notification Service Extension 有自己的 manifest,宣告它用到的 App Group UserDefaults(1C8F.1)")
    func extensionDeclaresItsUsage() throws {
        let declared = try Self.declared("src/App/PurrdrNotificationService/PrivacyInfo.xcprivacy")
        #expect(declared[Self.defaults] == ["1C8F.1"])
        // extension 只連結 PurrdrNotificationContent:它用到什麼就要宣告什麼
        let usedByExtension = Self.used(in: "src/PurrdrNotificationContent")
            .union(Self.used(in: "src/App/PurrdrNotificationService"))
        for category in usedByExtension {
            #expect(declared[category]?.isEmpty == false, "extension 用到 \(category) 但沒宣告")
        }
    }

    @Test("桌面小工具與即時動態 extension(#763)有自己的 manifest,宣告它讀 App Group UserDefaults(1C8F.1)")
    func widgetExtensionDeclaresItsUsage() throws {
        let declared = try Self.declared("src/App/PurrdrWidgets/PrivacyInfo.xcprivacy")
        #expect(declared[Self.defaults] == ["1C8F.1"])
        let usedByExtension = Self.used(in: "src/PurrdrNotificationContent").union(Self.used(in: "src/App/PurrdrWidgets"))
        for category in usedByExtension {
            #expect(declared[category]?.isEmpty == false, "小工具 extension 用到 \(category) 但沒宣告")
        }
    }
}
