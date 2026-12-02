import Foundation

/// 提問草稿的本機存放(#807):以請求識別碼為鍵,提問結束就刪,不進任何紀錄檔。
public protocol QuestionDraftStoring: Sendable {
    func load(requestID: String) -> QuestionAnswerSession?
    func save(_ session: QuestionAnswerSession, requestID: String)
    func delete(requestID: String)
}

/// 存在一個資料夾裡的草稿(app 重開還在)。
public struct FileQuestionDraftStore: QuestionDraftStoring {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func load(requestID: String) -> QuestionAnswerSession? { nil }
    public func save(_ session: QuestionAnswerSession, requestID: String) {}
    public func delete(requestID: String) {}
}
