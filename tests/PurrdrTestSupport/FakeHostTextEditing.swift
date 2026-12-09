import Foundation
import PurrdrCore

/// 主機文字檔編輯(`files.text.*`,#1140)的記憶體替身:每個檔案有內容與版本(寫入一次版本加一),
/// 版本不符走結果(`versionMismatch`),不帶版本是新增(已存在丟 `alreadyExists`)。
public final class FakeHostTextEditing: HostTextEditing, @unchecked Sendable {
    public struct WriteCall: Equatable, Sendable {
        public var path: String
        public var text: String
        public var expectedVersion: String?

        public init(path: String, text: String, expectedVersion: String?) {
            self.path = path
            self.text = text
            self.expectedVersion = expectedVersion
        }
    }

    private struct File {
        var data: Data
        var revision: Int
    }

    private let lock = NSLock()
    private var files: [String: File] = [:]
    private var _writeCalls: [WriteCall] = []
    private var _readCalls: [String] = []
    private var readFailure: (any Error)?
    private var writeFailure: (any Error)?

    public init(files: [String: String] = [:]) {
        for (path, text) in files { self.files[path] = File(data: Data(text.utf8), revision: 1) }
    }

    public var writeCalls: [WriteCall] { lock.withLock { _writeCalls } }
    public var readCalls: [String] { lock.withLock { _readCalls } }

    public func version(of path: String) -> String? { lock.withLock { files[path].map { Self.version($0.revision) } } }
    public func text(at path: String) -> String? { lock.withLock { files[path].map { String(decoding: $0.data, as: UTF8.self) } } }

    /// 模擬 Agent 同時改了檔案:換內容、版本加一。
    public func externallyChange(_ path: String, to text: String) {
        lock.withLock {
            let revision = (files[path]?.revision ?? 0) + 1
            files[path] = File(data: Data(text.utf8), revision: revision)
        }
    }

    /// 放進不是 UTF-8 的內容。
    public func putBinary(_ data: Data, at path: String) { lock.withLock { files[path] = File(data: data, revision: 1) } }

    public func failReads(with error: (any Error)?) { lock.withLock { readFailure = error } }
    public func failWrites(with error: (any Error)?) { lock.withLock { writeFailure = error } }

    public func filesTextRead(path: String) async throws -> HostTextFile {
        try lock.withLock {
            _readCalls.append(path)
            if let readFailure { throw readFailure }
            guard let file = files[path] else { throw HostFileManagementError.notFound }
            guard file.data.count <= HostTextLimits.maximumBytes else { throw HostFileManagementError.tooLarge }
            guard let text = String(data: file.data, encoding: .utf8) else { throw HostTextError.notUTF8 }
            return HostTextFile(path: path, text: text, version: Self.version(file.revision), size: file.data.count)
        }
    }

    public func filesTextWrite(path: String, text: String, expectedVersion: String?) async throws -> HostTextWriteOutcome {
        try lock.withLock {
            _writeCalls.append(WriteCall(path: path, text: text, expectedVersion: expectedVersion))
            if let writeFailure { throw writeFailure }
            let data = Data(text.utf8)
            guard data.count <= HostTextLimits.maximumBytes else { throw HostFileManagementError.tooLarge }
            guard let expectedVersion else {
                guard files[path] == nil else { throw HostTextError.alreadyExists }
                files[path] = File(data: data, revision: 1)
                return .written(version: Self.version(1), size: data.count)
            }
            guard let file = files[path] else { throw HostFileManagementError.notFound }
            guard Self.version(file.revision) == expectedVersion else {
                return .versionMismatch(currentVersion: Self.version(file.revision), size: file.data.count)
            }
            files[path] = File(data: data, revision: file.revision + 1)
            return .written(version: Self.version(file.revision + 1), size: data.count)
        }
    }

    private static func version(_ revision: Int) -> String { "v\(revision)" }
}
