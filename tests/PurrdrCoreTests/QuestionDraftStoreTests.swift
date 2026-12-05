import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 提問草稿的本機存放(#807):以請求識別碼為鍵,重開還在,刪除後沒了。
@Suite("提問草稿存放", .timeLimit(.minutes(1)))
struct QuestionDraftStoreTests {
    private static func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "purrdr-drafts-\(UUID().uuidString)")
    }

    private static func draft() -> QuestionAnswerSession {
        var session = QuestionAnswerSession(content: .init(questions: [.init(question: "Q", options: [.init(label: "甲")], multiSelect: true)]))
        session.tapOption(0)
        session.setCustomText("備註", of: 0)
        return session
    }

    @Test("存了之後換一個 store 實例(模擬 app 重開)還讀得到")
    func survivesReopen() {
        let directory = Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        FileQuestionDraftStore(directory: directory).save(Self.draft(), requestID: "req-1")

        #expect(FileQuestionDraftStore(directory: directory).load(requestID: "req-1") == Self.draft())
        #expect(FileQuestionDraftStore(directory: directory).load(requestID: "req-2") == nil)
    }

    @Test("刪除後讀不到;刪不存在的不出錯")
    func deleteRemovesDraft() {
        let directory = Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileQuestionDraftStore(directory: directory)
        store.save(Self.draft(), requestID: "req-1")

        store.delete(requestID: "req-1")
        store.delete(requestID: "never")

        #expect(store.load(requestID: "req-1") == nil)
    }

    @Test("請求識別碼含路徑字元也不會寫到資料夾外")
    func hostileRequestIDStaysInsideDirectory() {
        let directory = Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileQuestionDraftStore(directory: directory)

        store.save(Self.draft(), requestID: "../../escape")

        #expect(store.load(requestID: "../../escape") == Self.draft())
        let escaped = directory.deletingLastPathComponent().deletingLastPathComponent().appending(path: "escape")
        #expect(!FileManager.default.fileExists(atPath: escaped.path))
    }
}
