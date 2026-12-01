#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 可還原的主機寫入(ADR-0002):安裝會記下改過的使用者檔案原本的樣子，還原後主機與安裝前完全相同。
///
/// 用一個玩具功能測：在 `.toolrc` 末尾加一行，並在 `~/.purrdr/toy/` 放一支腳本。
@Suite("可還原的主機寫入")
struct ReversibleHostWriteTests {
    static let rc: HostPath = ".toolrc"
    let host: LocalShellHost
    let toy: ReversibleHostWrite

    init() throws {
        host = try LocalShellHost.temporary()
        toy = ReversibleHostWrite(channel: host, feature: HostWriteFeature(id: "toy", userFiles: [Self.rc]))
    }

    func write(_ text: String, to path: String, mode: Int = 0o644) throws {
        let url = host.url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    func contents(_ path: String) throws -> String {
        try String(contentsOf: host.url(path), encoding: .utf8)
    }

    /// 在原本的內容(沒有就是空的)末尾加一行。
    func installToy() async throws {
        try await toy.install { inspection in
            let current = inspection.read[Self.rc]?.contents ?? Data()
            return HostWritePlan(userFiles: [Self.rc: current + Data("source ~/.purrdr/toy/hook.sh\n".utf8)],
                                 ownFiles: ["hook.sh": .init(Data("echo hook\n".utf8), executable: true)])
        }
    }

    @Test("安裝後還原：整個家目錄與安裝前完全相同(內容、權限)")
    func restoreLeavesHomeExactlyAsBefore() async throws {
        try write("alias ll='ls -l'\n", to: ".toolrc", mode: 0o640)
        try write("unrelated", to: "notes.txt")
        let before = try DirectorySnapshot(of: host.home)

        try await installToy()
        #expect(try contents(".toolrc") == "alias ll='ls -l'\nsource ~/.purrdr/toy/hook.sh\n")
        #expect(FileManager.default.isExecutableFile(atPath: host.url(".purrdr/toy/hook.sh").path))
        #expect(try await toy.inspect().isInstalled)

        try await toy.restore { _, current, _ in current }

        let after = try DirectorySnapshot(of: host.home)
        #expect(after == before, "還原後不同:\n\(after)\n---\n\(before)")
        #expect(try await !toy.inspect().isInstalled)
    }

    @Test("安裝時才建立的檔案，還原時刪除")
    func restoreDeletesFileCreatedByInstall() async throws {
        let before = try DirectorySnapshot(of: host.home)

        try await installToy()
        #expect(try contents(".toolrc") == "source ~/.purrdr/toy/hook.sh\n")
        try await toy.restore { _, current, _ in current }

        #expect(try DirectorySnapshot(of: host.home) == before)
    }

    @Test("重複安裝：原本的內容永遠是第一次安裝前的樣子，不會把安裝後的內容存成原本的")
    func reinstallKeepsFirstOriginal() async throws {
        try write("original\n", to: ".toolrc")
        let before = try DirectorySnapshot(of: host.home)

        try await installToy()
        try await toy.install { inspection in
            #expect(inspection.original(of: Self.rc) == Data("original\n".utf8))
            return HostWritePlan(userFiles: [Self.rc: Data("original\nsource v2\n".utf8)], ownFiles: [:])
        }
        try await toy.restore { _, current, _ in current }

        #expect(try DirectorySnapshot(of: host.home) == before)
    }

    @Test("安裝後使用者又改了檔案：交給功能合併，保留使用者的修改")
    func restoreMergesUserChanges() async throws {
        try write("original\n", to: ".toolrc")
        try await installToy()
        try write("original\nsource ~/.purrdr/toy/hook.sh\nexport EDITOR=vim\n", to: ".toolrc")

        try await toy.restore { path, current, original in
            #expect(path == Self.rc)
            #expect(original == Data("original\n".utf8))
            let kept = String(decoding: current, as: UTF8.self).split(separator: "\n").filter { !$0.contains(".purrdr") }
            return Data((kept.joined(separator: "\n") + "\n").utf8)
        }

        #expect(try contents(".toolrc") == "original\nexport EDITOR=vim\n")
        #expect(!FileManager.default.fileExists(atPath: host.url(".purrdr").path))
    }

    @Test("沒安裝時還原：什麼都不改")
    func restoreWithoutInstallChangesNothing() async throws {
        try write("original\n", to: ".toolrc")
        let before = try DirectorySnapshot(of: host.home)

        try await toy.restore { _, current, _ in current }

        #expect(try DirectorySnapshot(of: host.home) == before)
    }

    @Test("讀取與寫入之間檔案被改了：整批不寫，主機維持原狀")
    func installRefusesWhenFileChangesMidway() async throws {
        try write("original\n", to: ".toolrc")
        let racing = ReversibleHostWrite(channel: host, feature: HostWriteFeature(id: "toy", userFiles: [Self.rc]))

        await #expect(throws: HostFilesError.changedSinceRead(Self.rc)) {
            try await racing.install { inspection in
                // 讀完之後、寫入之前，使用者在主機上改了檔案。
                try write("edited meanwhile\n", to: ".toolrc")
                return HostWritePlan(userFiles: [Self.rc: (inspection.read[Self.rc]?.contents ?? Data()) + Data("x\n".utf8)], ownFiles: [:])
            }
        }

        #expect(try contents(".toolrc") == "edited meanwhile\n")
        #expect(!FileManager.default.fileExists(atPath: host.url(".purrdr").path))
    }

    // MARK: 安裝紀錄格式(#790)

    private func journalData() throws -> Data { try Data(contentsOf: host.url(".purrdr/toy/journal.json")) }

    private func journalObject() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: journalData()) as? [String: Any] ?? [:]
    }

    @Test("新格式:紀錄只記安裝後內容的 SHA-256,不存完整內容")
    func journalStoresDigestOnly() async throws {
        try write("original\n", to: ".toolrc")
        try await installToy()

        let entry = try #require((try journalObject()["entries"] as? [[String: Any]])?.first)
        #expect(entry["installed"] == nil)
        // 獨立算出的 SHA-256(shasum),不是用被測的程式算。
        let installed = try Data(contentsOf: host.url(".toolrc"))
        let expected = try shasum(installed)
        #expect(entry["installedDigest"] as? String == expected)
    }

    @Test("新格式還原:與安裝後相同 → 換回安裝前;使用者改過 → 交給 merge")
    func restoreByDigest() async throws {
        try write("original\n", to: ".toolrc")
        try await installToy()
        let before = try DirectorySnapshot(of: host.home)
        try await toy.restore { _, _, _ in Issue.record("內容相同不該呼叫 merge"); return Data() }
        #expect(try contents(".toolrc") == "original\n")
        _ = before

        try await installToy()
        try write("original\nsource ~/.purrdr/toy/hook.sh\nexport A=1\n", to: ".toolrc")
        try await toy.restore { _, current, original in
            #expect(original == Data("original\n".utf8))
            return Data(String(decoding: current, as: UTF8.self).split(separator: "\n").filter { !$0.contains(".purrdr") }.joined(separator: "\n").utf8) + Data("\n".utf8)
        }
        #expect(try contents(".toolrc") == "original\nexport A=1\n")
    }

    private func writeLegacyJournal(installed: String, original: String?) throws {
        let entry = HostWriteJournal.Entry(path: ".toolrc", original: original.map { Data($0.utf8) }, installed: Data(installed.utf8))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try write(String(decoding: encoder.encode(HostWriteJournal(entries: [entry])), as: UTF8.self), to: ".purrdr/toy/journal.json")
        let raw = try journalObject()
        #expect((raw["entries"] as? [[String: Any]])?.first?["installed"] != nil, "手寫的舊格式要有 installed")
    }

    @Test("舊格式紀錄(含完整 installed):仍可還原,內容相同時換回安裝前")
    func legacyJournalRestores() async throws {
        try write("original\nsource ~/.purrdr/toy/hook.sh\n", to: ".toolrc")
        try writeLegacyJournal(installed: "original\nsource ~/.purrdr/toy/hook.sh\n", original: "original\n")
        #expect(try await toy.inspect().isInstalled)

        try await toy.restore { _, _, _ in Issue.record("內容相同不該呼叫 merge"); return Data() }

        #expect(try contents(".toolrc") == "original\n")
        #expect(!FileManager.default.fileExists(atPath: host.url(".purrdr").path))
    }

    @Test("舊格式紀錄:安裝後使用者又改過 → 交給 merge")
    func legacyJournalMergesUserChanges() async throws {
        try write("original\nsource ~/.purrdr/toy/hook.sh\nexport A=1\n", to: ".toolrc")
        try writeLegacyJournal(installed: "original\nsource ~/.purrdr/toy/hook.sh\n", original: "original\n")

        try await toy.restore { _, current, original in
            #expect(original == Data("original\n".utf8))
            return Data("original\nexport A=1\n".utf8)
        }

        #expect(try contents(".toolrc") == "original\nexport A=1\n")
    }

    @Test("內容與雜湊都在的紀錄:以內容為準")
    func contentWinsOverDigest() {
        let entry = HostWriteJournal.Entry(path: "a", original: nil, installed: Data("x".utf8))
        var both = entry
        both.installedDigest = "0000"
        #expect(both.matchesInstalled(Data("x".utf8)))
        #expect(!both.matchesInstalled(Data("y".utf8)))
    }

    @Test("原本的內容太大(編碼後單一內容超過指令上限):丟「內容太大」,主機完全不變")
    func hugeOriginalIsRefusedWithoutChanges() async throws {
        try write(String(repeating: "a", count: 100 * 1024) + "\n", to: ".toolrc")
        let before = try DirectorySnapshot(of: host.home)

        await #expect(throws: HostFilesError.contentTooLarge) { try await installToy() }

        #expect(try DirectorySnapshot(of: host.home) == before)
    }

    @Test("分批安裝時使用者檔案那批被拒絕:不留下安裝紀錄(不會誤判成已安裝)")
    func batchedInstallFailureLeavesNoJournal() async throws {
        let big = String(repeating: "a", count: 40 * 1024) + "\n"
        try write(big, to: ".toolrc")

        await #expect(throws: HostFilesError.changedSinceRead(Self.rc)) {
            try await toy.install { inspection in
                try write("edited meanwhile\n", to: ".toolrc")
                return HostWritePlan(userFiles: [Self.rc: Data((big + big).utf8)], ownFiles: [:])
            }
        }

        #expect(try contents(".toolrc") == "edited meanwhile\n")
        #expect(!FileManager.default.fileExists(atPath: host.url(".purrdr").path))
        #expect(try await !toy.inspect().isInstalled)
    }

    private func shasum(_ data: Data) throws -> String {
        let url = host.home.appendingPathComponent("digest-input.tmp")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        process.arguments = ["-a", "256", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return String(out.split(separator: " ")[0])
    }
}
#endif
