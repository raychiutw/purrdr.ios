import Foundation
import PurrdrCore
import Synchronization

/// 記憶體裡的一次 exec:測試扮演指令的另一端(讀 app 寫進 stdin 的位元組、送 stdout 與結束狀態)。
final class ScriptedExecSession: ExecSession, Sendable {
    let output: AsyncThrowingStream<ExecOutput, any Error>
    private let outputContinuation: AsyncThrowingStream<ExecOutput, any Error>.Continuation
    /// app 寫進 stdin 的每一塊。
    let stdin: AsyncStream<Data>
    private let stdinContinuation: AsyncStream<Data>.Continuation
    private let state = Mutex<(written: Data, stdinClosed: Bool, closed: Bool)>((Data(), false, false))

    init() {
        (output, outputContinuation) = AsyncThrowingStream.makeStream()
        (stdin, stdinContinuation) = AsyncStream.makeStream()
    }

    var written: Data { state.withLock { $0.written } }
    var stdinClosed: Bool { state.withLock { $0.stdinClosed } }
    var closed: Bool { state.withLock { $0.closed } }

    func write(_ data: Data) async throws {
        state.withLock { $0.written.append(data) }
        stdinContinuation.yield(data)
    }

    func closeStdin() async {
        state.withLock { $0.stdinClosed = true }
        stdinContinuation.finish()
    }

    func close() async {
        state.withLock { $0.closed = true }
        stdinContinuation.finish()
        outputContinuation.finish()
    }

    func sendStdout(_ data: Data) { outputContinuation.yield(.stdout(data)) }
    func sendStderr(_ text: String) { outputContinuation.yield(.stderr(Data(text.utf8))) }
    func exit(_ code: Int32) {
        outputContinuation.yield(.exit(code: code))
        outputContinuation.finish()
    }
}
