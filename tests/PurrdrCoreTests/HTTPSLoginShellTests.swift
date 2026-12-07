import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 登入 Shell 經主機服務(purrdr.host#208):經真正的 WebSocket 連假的主機服務。
@Suite("HTTPS 登入 Shell")
struct HTTPSLoginShellTests {
    private static func host(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }, sleep: RecordingSleeper().sleep)
    }

    private static func settings(_ change: (inout FakeHostService.Settings) -> Void = { _ in }) -> FakeHostService.Settings {
        var settings = FakeHostService.Settings()
        settings.features = ["login_shell"]
        change(&settings)
        return settings
    }

    private static func sent(_ service: FakeHostService, _ type: String) -> [NSDictionary] {
        service.messages(ofType: type).map { NSDictionary(dictionary: $0) }
    }

    private static func output(_ text: String, shell: String = "sh1") -> String {
        let object: [String: Any] = ["type": "shell.output", "shell_id": shell, "bytes": Data(text.utf8).base64EncodedString()]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self)
    }

    private static func next(_ iterator: inout AsyncStream<LoginShellEvent>.Iterator) async -> LoginShellEvent? {
        await iterator.next()
    }

    @Test("主機沒有 login_shell:不支援,開啟丟 unsupported")
    func unsupportedHost() async throws {
        let service = try await FakeHostService.start(.init())
        defer { Task { await service.stop() } }
        let host = Self.host(service)

        #expect(try await host.supportsLoginShell() == false)
        await #expect(throws: HostServiceError.self) { _ = try await host.openLoginShell(columns: 40, rows: 12) }
        #expect(service.messages(ofType: "shell.open").isEmpty)
    }

    @Test("開啟:送格數、回 shell_id;輸出、輸入、調整尺寸都帶這個 shell_id")
    func openSendsAndReceives() async throws {
        let service = try await FakeHostService.start(Self.settings())
        defer { Task { await service.stop() } }

        let shell = try await Self.host(service).openLoginShell(columns: 40, rows: 12)
        #expect(shell.id == "sh1")
        let open = try #require(service.messages(ofType: "shell.open").first)
        #expect(open["columns"] as? Int == 40)
        #expect(open["rows"] as? Int == 12)

        try await service.push(Self.output("hello"))
        var events = shell.events.makeAsyncIterator()
        #expect(await events.next() == .output(Data("hello".utf8)))

        try await shell.send(bytes: Data([0x6C, 0x73, 0x0D]))
        try await shell.resize(columns: 60, rows: 20)
        // 輸入不等回應:用一個有回應的請求確認前面的已送達主機。
        try await shell.close()
        #expect(Self.sent(service, "shell.input") == [
            NSDictionary(dictionary: ["type": "shell.input", "shell_id": "sh1", "bytes": Data([0x6C, 0x73, 0x0D]).base64EncodedString()]),
        ])
        #expect(Self.sent(service, "shell.resize") == [
            NSDictionary(dictionary: ["type": "shell.resize", "shell_id": "sh1", "columns": 60, "rows": 20]),
        ])
    }

    @Test("手動關閉:送 shell.close,事件以 closed 結束")
    func closeEndsShell() async throws {
        let service = try await FakeHostService.start(Self.settings())
        defer { Task { await service.stop() } }

        let shell = try await Self.host(service).openLoginShell(columns: 40, rows: 12)
        try await shell.close()

        var events: [LoginShellEvent] = []
        for await event in shell.events { events.append(event) }
        #expect(events == [.closed(reason: "closed", exitCode: nil)])
        #expect(service.messages(ofType: "shell.close").count == 1)
    }

    @Test("放開(detach):送 shell.detach、事件結束,不是關閉")
    func detachKeepsShellRunning() async throws {
        let service = try await FakeHostService.start(Self.settings())
        defer { Task { await service.stop() } }

        let shell = try await Self.host(service).openLoginShell(columns: 40, rows: 12)
        await shell.detach()

        var events: [LoginShellEvent] = []
        for await event in shell.events { events.append(event) }
        #expect(events.isEmpty)
        // detach 不等回應(post 即返回),輪詢到主機收到。
        try await eventually { service.messages(ofType: "shell.detach").count >= 1 }
        #expect(service.messages(ofType: "shell.detach").count == 1)
        #expect(service.messages(ofType: "shell.close").isEmpty)
    }

    @Test("重新 attach:第一則是重播,接著是輸入模式,之後的新輸出接續")
    func attachReplaysThenStreams() async throws {
        let service = try await FakeHostService.start(Self.settings { $0.shellReplayChunks = [Data("old ".utf8), Data("output".utf8)] })
        defer { Task { await service.stop() } }

        let shell = try await Self.host(service).attachLoginShell(id: "sh1", columns: 40, rows: 12)
        var events = shell.events.makeAsyncIterator()

        #expect(await events.next() == .replay(TerminalReplay(columns: 40, rows: 12, bytes: Data("old output".utf8))))
        #expect(await events.next() == .inputModes(LoginShellInputModes(applicationCursor: true, bracketedPaste: true)))
        try await service.push(Self.output("new"))
        #expect(await events.next() == .output(Data("new".utf8)))
        let attach = try #require(service.messages(ofType: "shell.attach").first)
        #expect(attach["shell_id"] as? String == "sh1")
        #expect(attach["columns"] as? Int == 40)
    }

    @Test("attach 不認得或已結束的 shell:丟 notFound")
    func attachUnknownShell() async throws {
        let service = try await FakeHostService.start(Self.settings())
        defer { Task { await service.stop() } }

        await #expect(throws: LoginShellError.notFound) {
            _ = try await Self.host(service).attachLoginShell(id: "gone", columns: 40, rows: 12)
        }
    }

    @Test("唯讀裝置開啟被拒;3 個上限回 limitReached")
    func openRefusals() async throws {
        let readOnly = try await FakeHostService.start(Self.settings { $0.readOnlyTokens = ["token-ok"] })
        defer { Task { await readOnly.stop() } }
        await #expect(throws: HostServiceError.readOnlyDevice) { _ = try await Self.host(readOnly).openLoginShell(columns: 40, rows: 12) }

        let full = try await FakeHostService.start(Self.settings { $0.shellOpenErrorCode = "shell_limit_reached" })
        defer { Task { await full.stop() } }
        await #expect(throws: LoginShellError.limitReached) { _ = try await Self.host(full).openLoginShell(columns: 40, rows: 12) }
    }

    @Test("別的 shell 的輸出不會混進來;WSS 斷線時以 disconnected 結束(shell 仍在主機上)")
    func filtersByShellAndReportsDrop() async throws {
        let service = try await FakeHostService.start(Self.settings())
        defer { Task { await service.stop() } }

        let shell = try await Self.host(service).openLoginShell(columns: 40, rows: 12)
        try await service.push(Self.output("other", shell: "sh2"))
        try await service.push(Self.output("mine"))
        var events = shell.events.makeAsyncIterator()
        #expect(await events.next() == .output(Data("mine".utf8)))

        await service.dropConnections()
        var rest: [LoginShellEvent] = []
        while let event = await events.next() { rest.append(event) }
        #expect(rest.last == .disconnected)
    }
}
