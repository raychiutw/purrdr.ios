import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@Suite("HTTPS:新增專案、Bot、Bot 群組")
struct HTTPSSourceCreationTests {
    @Test("主機服務還沒有這些訊息:回報沒有這項能力,不送任何請求")
    func noCapability() async throws {
        let service = InMemoryHostService()
        let connection = service.connection()

        #expect(try await connection.creationCatalog() == nil)
        await #expect(throws: HostServiceError.unsupported("source_creation")) {
            try await connection.create(.init(requestID: "1", sourceID: "nimbus", item: .botGroup(.init(name: "a", botIDs: ["b"]))))
        }
    }
}
