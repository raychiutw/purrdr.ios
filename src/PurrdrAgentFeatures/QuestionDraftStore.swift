import Foundation

/// 提問草稿的本機存放(#807):以請求識別碼為鍵,提問結束就刪,不進任何紀錄檔。
public protocol QuestionDraftStoring: Sendable {
    func load(requestID: String) -> QuestionAnswerSession?
    func save(_ session: QuestionAnswerSession, requestID: String)
    func delete(requestID: String)
    /// 目前存著草稿的請求識別碼。
    func storedRequestIDs() -> [String]
}

/// 存在一個資料夾裡的草稿(app 重開還在)。檔名是識別碼的十六進位,不會寫到資料夾外。
public struct FileQuestionDraftStore: QuestionDraftStoring {
    private static let fileExtension = "json"
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func load(requestID: String) -> QuestionAnswerSession? {
        guard let data = try? Data(contentsOf: fileURL(requestID)) else { return nil }
        return try? JSONDecoder().decode(QuestionAnswerSession.self, from: data)
    }

    public func save(_ session: QuestionAnswerSession, requestID: String) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(requestID), options: .atomic)
    }

    public func delete(requestID: String) {
        try? FileManager.default.removeItem(at: fileURL(requestID))
    }

    public func storedRequestIDs() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name in
            let url = URL(fileURLWithPath: name)
            guard url.pathExtension == Self.fileExtension else { return nil }
            return Self.decodeID(url.deletingPathExtension().lastPathComponent)
        }
    }

    private func fileURL(_ requestID: String) -> URL {
        let hex = requestID.utf8.map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: hex).appendingPathExtension(Self.fileExtension)
    }

    private static func decodeID(_ hex: String) -> String? {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            guard let end = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex), let byte = UInt8(hex[index..<end], radix: 16) else { return nil }
            bytes.append(byte)
            index = end
        }
        return String(bytes: bytes, encoding: .utf8)
    }
}
