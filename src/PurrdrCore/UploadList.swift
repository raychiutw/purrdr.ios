import Foundation

/// 使用者訊息裡的上傳清單(主機排好,`welcome.features` 有 `uploads`,purrdr.host#349、spec #1401)。
/// app 不比對訊息文字或路徑:`found` 帶使用者打的字、圖片張數與依序不重複的上傳項目;
/// `unknown`(主機看不懂來源註記)時退回顯示原文並記診斷;沒有上傳內容時訊息不帶它。
public struct UploadList: Sendable, Equatable, Codable {
    public enum State: String, Sendable, Codable { case found, unknown }
    public struct Item: Sendable, Equatable, Codable {
        public enum Kind: String, Sendable, Codable { case image, file }
        public var kind: Kind
        public var path: String
        public init(kind: Kind, path: String) {
            self.kind = kind
            self.path = path
        }
    }

    public var state: State
    /// 拿掉上傳標記與路徑行之後使用者打的字(`found` 才有)。
    public var text: String?
    public var imageCount: Int?
    public var items: [Item]

    public init(state: State, text: String? = nil, imageCount: Int? = nil, items: [Item] = []) {
        self.state = state
        self.text = text
        self.imageCount = imageCount
        self.items = items
    }

    /// 解主機訊息 JSON 的 `uploads` 物件;較新主機才有的 state 當 `unknown`(退回原文並記診斷,不悄悄當作沒有)。
    static func decode(from object: [String: Any]) -> UploadList? {
        guard let raw = object["uploads"] as? [String: Any], let name = raw["state"] as? String else { return nil }
        let state = State(rawValue: name) ?? .unknown
        let items = (raw["items"] as? [[String: Any]] ?? []).compactMap { item -> Item? in
            guard let kind = (item["kind"] as? String).flatMap(Item.Kind.init(rawValue:)), let path = item["path"] as? String else { return nil }
            return Item(kind: kind, path: path)
        }
        return UploadList(state: state, text: raw["text"] as? String, imageCount: raw["image_count"] as? Int, items: items)
    }

    var wireObject: [String: Any] {
        var object: [String: Any] = ["state": state.rawValue]
        object["text"] = text
        object["image_count"] = imageCount
        if !items.isEmpty { object["items"] = items.map { ["kind": $0.kind.rawValue, "path": $0.path] } }
        return object
    }
}

/// 使用者訊息在畫面上的內容(三處共用:聊天項目、列表預覽、可讀訊息判斷)。
package struct UserMessageContent: Equatable {
    package var text: String
    package var imageCount: Int
    package var imagePaths: [String]
    package var filePaths: [String]
}

extension TranscriptMessage {
    /// 讀主機的上傳清單;沒有(舊版主機、沒有上傳)或 `unknown` 就是文字原樣與圖片區塊張數。
    package func userContent(texts: [String], images: Int) -> UserMessageContent {
        if let uploads, uploads.state == .found {
            return UserMessageContent(
                text: uploads.text ?? "", imageCount: uploads.imageCount ?? images,
                imagePaths: uploads.items.filter { $0.kind == .image }.map(\.path),
                filePaths: uploads.items.filter { $0.kind == .file }.map(\.path))
        }
        return UserMessageContent(
            text: texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), imageCount: images, imagePaths: [], filePaths: [])
    }
}
