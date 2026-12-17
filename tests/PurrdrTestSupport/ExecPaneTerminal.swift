import Foundation
import PurrdrCore
import PurrdrSSH

// 錄製的 `herdr terminal session control` 串流回放(只給測試用,#783):app 的 Pane 終端機一律經主機服務,
// 不再在 SSH 上執行這個指令;這裡保留的是「錄下來的真實 frame 與關閉原因能被正確判讀」的守門。
// 讀 stdout、寫 stdin 的 wire 轉換也只在測試(出貨的 target 沒有,`NoSSHHostOperationsGuardTests`)。

/// 只實作 Pane 終端機的連線:在主機通道上執行 `terminalSessionControl` 並讀它的 stdout。
struct ExecPaneTerminalConnection: ForwardingHostConnection {
    let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
    let channel: any HostChannel
    let herdr: HerdrInstallation

    func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool) async throws -> PaneTerminalConnection {
        let command = HerdrCommand.terminalSessionControl(target: target, columns: columns, rows: rows, takeover: takeover, herdr: herdr)
        return PaneTerminalConnection.exec(try await channel.execute(command))
    }
}

extension PaneTerminalClient {
    /// 測試用:Pane 終端機經主機通道的 exec session(回放錄製的串流)。
    public init(channel: any HostChannel, herdr: HerdrInstallation = HerdrInstallation()) {
        self.init(connection: ExecPaneTerminalConnection(channel: channel, herdr: herdr))
    }
}

extension PaneTerminalConnection {
    /// 讀 `herdr terminal session control` 的 stdout;輸入寫進它的 stdin。
    static func exec(_ session: any ExecSession) -> PaneTerminalConnection {
        let (events, continuation) = AsyncStream<PaneTerminalEvent>.makeStream()
        let reader = Task { await ExecTerminalStream.read(session.output, into: continuation) }
        return PaneTerminalConnection(
            events: events, transport: ExecSessionTerminalTransport(session: session, reader: reader), isViewOnly: false)
    }
}

/// 輸入寫進 control 的 stdin。
private struct ExecSessionTerminalTransport: PaneTerminalTransport {
    var supportsReplay: Bool { false }

    let session: any ExecSession
    let reader: Task<Void, Never>

    func send(_ input: TerminalInput) async throws {
        try await session.write(ExecTerminalStream.line(input))
    }

    /// 送 `terminal.release` 後關閉通道。
    func release() async {
        try? await session.write(ExecTerminalStream.line(.release))
        await session.closeStdin()
        await session.close()
        reader.cancel()
    }
}

enum ExecTerminalStream {
    /// 一行 NDJSON(含結尾換行)。
    static func line(_ input: TerminalInput) -> Data {
        let json: String
        switch input {
        case .bytes(let data):
            json = #"{"type":"terminal.input","bytes":"\#(data.base64EncodedString())"}"#
        case .resize(let columns, let rows):
            json = #"{"type":"terminal.resize","cols":\#(columns),"rows":\#(rows),"cell_width_px":0,"cell_height_px":0}"#
        case .scroll(let direction, let lines, let column, let row, let source):
            json = #"{"type":"terminal.scroll","direction":"\#(direction.rawValue)","lines":\#(lines),"source":"\#(source.rawValue)","column":\#(column),"row":\#(row),"modifiers":0}"#
        case .release:
            json = #"{"type":"terminal.release"}"#
        }
        return Data(json.utf8) + [0x0A]
    }

    static func read(_ output: AsyncThrowingStream<ExecOutput, any Error>, into continuation: AsyncStream<PaneTerminalEvent>.Continuation) async {
        var buffer = Data()
        var stderr = Data()
        var exitCode: Int32 = 0
        do {
            for try await event in output {
                switch event {
                case .stdout(let data):
                    buffer.append(data)
                    while let newline = buffer.firstIndex(of: 0x0A) {
                        let line = buffer[buffer.startIndex..<newline]
                        buffer.removeSubrange(buffer.startIndex...newline)
                        switch StreamLine(line) {
                        case .frame(let frame):
                            continuation.yield(.frame(frame))
                        case .closed(let reason):
                            continuation.yield(.closed(reason))
                            continuation.finish()
                            return
                        case nil:
                            continue
                        }
                    }
                case .stderr(let data):
                    stderr.append(data)
                case .exit(let code, _):
                    exitCode = code
                }
            }
        } catch {
            continuation.yield(.disconnected)
            continuation.finish()
            return
        }
        // 沒收到 terminal.closed 就結束:exit 0 是連線被切(超大輸入、client 被殺、通道斷);
        // 非 0 是 herdr 根本沒跑起來(找不到 herdr、handshake 失敗)。
        if exitCode == 0 {
            continuation.yield(.disconnected)
        } else {
            let message = String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            continuation.yield(.failed(
                TerminalFailureReason(code: HostSideTerminalClose.code(failedStderr: message), hostAdvertisesCodes: true),
                exitCode: exitCode, message: message))
        }
        continuation.finish()
    }

    /// stdout 的一行。不認得的訊息回傳 `nil`(herdr 文件:其他伺服器訊息丟棄)。
    private enum StreamLine {
        case frame(TerminalFrame)
        case closed(TerminalCloseReason)

        init?(_ line: Data) {
            guard let wire = try? JSONDecoder().decode(WireMessage.self, from: line) else { return nil }
            switch wire.type {
            case "terminal.frame":
                guard let seq = wire.seq, let width = wire.width, let height = wire.height,
                      let base64 = wire.bytes, let bytes = Data(base64Encoded: base64) else { return nil }
                self = .frame(TerminalFrame(seq: seq, columns: width, rows: height, full: wire.full ?? false, bytes: bytes))
            case "terminal.closed":
                self = .closed(TerminalCloseReason(code: HostSideTerminalClose.code(closedReason: wire.reason), hostAdvertisesCodes: true))
            default:
                return nil
            }
        }
    }

    private struct WireMessage: Decodable {
        var type: String
        var seq: UInt64?
        var width: Int?
        var height: Int?
        var full: Bool?
        var bytes: String?
        var reason: String?
    }
}
