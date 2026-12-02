import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// SSH 主機的取檔、上傳、git 先走主機服務(#757);主機服務不可用時照實回報錯誤(不退回 SSH 腳本)。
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
        "主機服務還沒裝、太舊或沒配對：照實回報錯誤，不退回舊路徑(#752 決議)",
        arguments: [
            HostFileFetchError.unsupported as any Error, HostServiceBridgeError.notInstalled, HostServiceBridgeError.updateRequired,
            HostServiceError.notPaired,
        ])
    func filesSurfaceErrors(failure: any Error) async throws {
        let calls = Calls()
        let files = HostServiceFirstFiles(
            hostService: FakeFiles(name: "service", calls: calls, failure: failure), legacy: FakeFiles(name: "legacy", calls: calls))

        await #expect(throws: (any Error).self) { try await files.status(of: Self.target) }
        await #expect(throws: (any Error).self) { try await files.read(Self.target, version: HostFileVersion(checksum: "x"), offset: 0, length: 3) }
        #expect(await calls.names == ["service.status", "service.read"])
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

    @Test("上傳：主機服務沒有時照實回報錯誤，不退回舊路徑")
    func uploadsSurfaceErrors() async throws {
        let calls = Calls()
        let missing = HostServiceFirstUploads(
            hostService: FakeUploads(name: "service", calls: calls, failure: HostServiceBridgeError.notInstalled),
            legacy: FakeUploads(name: "legacy", calls: calls))

        await #expect(throws: HostServiceBridgeError.notInstalled) { try await missing.upload(Data([1]), named: Self.uploadName) }
        #expect(await calls.names == ["service.upload"])
    }

    @Test("git 變更頁：主機服務太舊時照實回報錯誤，不退回舊路徑")
    func gitChangesSurfaceErrors() async throws {
        let calls = Calls()
        let outdated = HostServiceError.hostServiceUpdateRequired(.gitChanges, installedVersion: "0.6.0")
        let missing = HostServiceFirstGit(
            hostService: FakeGit(name: "service", calls: calls, failure: outdated), legacy: FakeGit(name: "legacy", calls: calls))

        await #expect(throws: outdated) { try await missing.gitChanges(cwd: "/repo") }
        #expect(await calls.names == ["service.status"])
    }
}
