import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// SSH 主機的取檔、上傳、git 先走主機服務(#757);主機服務不可用時退回舊的 SSH 腳本。
@Suite("SSH 主機的取檔、上傳、git:主機服務優先")
struct HostServiceFirstCapabilitiesTests {
    private actor Calls {
        private(set) var names: [String] = []
        func record(_ name: String) { names.append(name) }
    }

    private struct FakeFiles: HostFileFetching {
        var name: String
        var calls: Calls
        var failure: (any Error)?

        func status(of target: HostFileTarget) async throws -> HostFileStatus {
            await calls.record("\(name).status")
            if let failure { throw failure }
            return .file(version: HostFileVersion(checksum: name), size: 3)
        }

        func read(_ target: HostFileTarget, version: HostFileVersion, offset: Int, length: Int) async throws -> Data {
            await calls.record("\(name).read")
            if let failure { throw failure }
            return Data(name.utf8)
        }
    }

    private struct FakeUploads: HostUploading {
        var name: String
        var calls: Calls
        var failure: (any Error)?

        func upload(_ data: Data, named name: HostUploadName) async throws -> String {
            await calls.record("\(self.name).upload")
            if let failure { throw failure }
            return "/home/demo/.purrdr/uploads/\(self.name)"
        }
    }

    private struct FakeGit: GitChangesReading {
        var name: String
        var calls: Calls
        var failure: (any Error)?

        func gitStatus(cwd: String) async throws -> GitWorkingTreeStatus {
            await calls.record("\(name).status")
            if let failure { throw failure }
            return GitWorkingTreeStatus(branch: name, files: [])
        }

        func gitDiff(cwd: String, path: String?) async throws -> GitDiffSet {
            await calls.record("\(name).diff")
            if let failure { throw failure }
            return GitDiffSet(files: [], truncated: false)
        }
    }

    private static let target = HostFileTarget(path: "/home/demo/a.txt", root: "/home/demo")
    private static let uploadName = HostUploadName("photo.png")!

    @Test("主機服務可用：取檔只走主機服務")
    func filesUseHostService() async throws {
        let calls = Calls()
        let files = HostServiceFirstFiles(
            hostService: FakeFiles(name: "service", calls: calls), legacy: FakeFiles(name: "legacy", calls: calls))

        let status = try await files.status(of: Self.target)

        #expect(status == .file(version: HostFileVersion(checksum: "service"), size: 3))
        #expect(await calls.names == ["service.status"])
    }

    @Test(
        "主機服務還沒裝、太舊或沒配對：退回舊路徑，之後也不再試主機服務(版本字串不會混用)",
        arguments: [
            HostFileFetchError.unsupported as any Error, HostServiceBridgeError.notInstalled, HostServiceBridgeError.updateRequired,
            HostServiceError.notPaired,
        ])
    func filesFallBackAndStayFallenBack(failure: any Error) async throws {
        let calls = Calls()
        let files = HostServiceFirstFiles(
            hostService: FakeFiles(name: "service", calls: calls, failure: failure), legacy: FakeFiles(name: "legacy", calls: calls))

        let status = try await files.status(of: Self.target)
        let chunk = try await files.read(Self.target, version: HostFileVersion(checksum: "legacy"), offset: 0, length: 3)

        #expect(status == .file(version: HostFileVersion(checksum: "legacy"), size: 3))
        #expect(chunk == Data("legacy".utf8))
        #expect(await calls.names == ["service.status", "legacy.status", "legacy.read"])
    }

    @Test("主機服務明確拒絕(權杖撤銷):照實回報，不退回舊路徑")
    func revokedTokenDoesNotFallBack() async throws {
        let calls = Calls()
        let files = HostServiceFirstFiles(
            hostService: FakeFiles(name: "service", calls: calls, failure: HostServiceError.deviceTokenRevoked),
            legacy: FakeFiles(name: "legacy", calls: calls))

        await #expect(throws: HostServiceError.deviceTokenRevoked) { try await files.status(of: Self.target) }
        #expect(await calls.names == ["service.status"])
    }

    @Test("上傳：主機服務可用走主機服務，沒有時退回舊路徑")
    func uploads() async throws {
        let calls = Calls()
        let available = HostServiceFirstUploads(
            hostService: FakeUploads(name: "service", calls: calls), legacy: FakeUploads(name: "legacy", calls: calls))
        let missing = HostServiceFirstUploads(
            hostService: FakeUploads(name: "service", calls: calls, failure: HostServiceBridgeError.notInstalled),
            legacy: FakeUploads(name: "legacy", calls: calls))

        let viaService = try await available.upload(Data([1]), named: Self.uploadName)
        let viaLegacy = try await missing.upload(Data([1]), named: Self.uploadName)

        #expect(viaService.hasSuffix("/service"))
        #expect(viaLegacy.hasSuffix("/legacy"))
        #expect(await calls.names == ["service.upload", "service.upload", "legacy.upload"])
    }

    @Test("git 變更頁：主機服務可用走主機服務(清單加 diff)，沒有時整頁退回舊路徑")
    func gitChanges() async throws {
        let calls = Calls()
        let available = HostServiceFirstGit(
            hostService: FakeGit(name: "service", calls: calls), legacy: FakeGit(name: "legacy", calls: calls))
        let missing = HostServiceFirstGit(
            hostService: FakeGit(name: "service", calls: calls, failure: HostServiceError.hostServiceUpdateRequired(.gitChanges, installedVersion: "0.6.0")),
            legacy: FakeGit(name: "legacy", calls: calls))

        let viaService = try await available.gitChanges(cwd: "/repo")
        let viaLegacy = try await missing.gitChanges(cwd: "/repo")

        #expect(viaService.status.branch == "service")
        #expect(viaLegacy.status.branch == "legacy")
        #expect(await calls.names == ["service.status", "service.diff", "service.status", "legacy.status", "legacy.diff"])
    }
}
