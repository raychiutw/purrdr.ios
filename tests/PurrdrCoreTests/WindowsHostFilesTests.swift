import Foundation
@testable import PurrdrCore
@testable import PurrdrSSH
import PurrdrTestSupport
import Testing

/// Windows 主機的主機檔案讀寫(#68,行為規格 §11.2「主題/YSK/用量的 CAS 寫入」)。
///
/// PowerShell 腳本本身只能在真的 Windows 上執行(`WindowsRealHostIntegrationTests`);這裡守通道層的約定
/// (指令走固定的 stub、腳本與參數經 stdin、不送 POSIX 腳本)與 client 對 Windows 輸出的解析。
@Suite("Windows 主機的主機檔案")
struct WindowsHostFilesTests {
    static let stub = WindowsHostScriptsTests.stub

    @Test("讀檔：命令列只有固定的 stub,PowerShell 腳本與參數經 stdin 送出;輸出的 home 行讓 client 知道家目錄")
    func readOverStdin() async throws {
        let host = FakeHost()
        let output = "purrdr-files 1\nuser demo\nhome C:/Users/demo\nfile 0 ab12:3 3\n{}\n\nmissing 1\n"
        await host.expect(Self.stub, reply: FakeReply(stdout: Data(output.utf8)))

        let read = try await HostFiles(channel: WindowsHostChannel(host)).read([".claude/settings.json", ".purrdr/x/journal.json"])

        #expect(read.user == "demo")
        #expect(read.home == "C:/Users/demo")
        #expect(read[".claude/settings.json"] == .file(Data("{}\n".utf8), version: HostFileVersion(checksum: "ab12:3")))
        #expect(read[".purrdr/x/journal.json"] == .missing)
        let stdin = try #require(await host.executions.first?.stdinText)
        #expect(stdin.contains("\n$a=@('.claude/settings.json','.purrdr/x/journal.json')\n"))
        #expect(stdin.hasSuffix("\n#purrdr-end-of-script\n"))
        #expect(!stdin.contains("cksum"), "POSIX 腳本不能送到 Windows")
    }

    /// Windows 讀檔的輸出(格式同 `HostFileScript.read`,多一行 home)。
    static func readOutput(_ files: [HostFileState]) -> Data {
        var output = HostFileRequest.readOutput(user: "demo", files: files)
        let header = Data("purrdr-files 1\nuser demo\n".utf8)
        output.replaceSubrange(0..<header.count, with: header + Data("home C:/Users/demo\n".utf8))
        return output
    }

    /// stdin 腳本裡 `$a=@('…','…')` 的參數(PowerShell 單引號規則)。
    static func arguments(inScript stdin: String) throws -> [String] {
        let line = try #require(stdin.split(separator: "\n").first { $0.hasPrefix("$a=@(") })
        var values: [String] = []
        var rest = line.dropFirst("$a=@(".count)
        while rest.first == "'" {
            rest = rest.dropFirst()
            var value = ""
            while let character = rest.first {
                rest = rest.dropFirst()
                if character == "'" {
                    if rest.first == "'" { value.append("'"); rest = rest.dropFirst() } else { break }
                } else {
                    value.append(character)
                }
            }
            values.append(value)
            if rest.first == "," { rest = rest.dropFirst() }
        }
        return values
    }

    /// 寫入指令裡每個 `put` 的路徑與內容。
    static func puts(inScript stdin: String) throws -> [String: Data] {
        let values = try arguments(inScript: stdin)
        var result: [String: Data] = [:]
        for start in stride(from: 0, to: values.count - 4, by: 5) where values[start] == "put" {
            result[values[start + 1]] = Data(base64Encoded: values[start + 3])
        }
        return result
    }

    static let windowsWrapper = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File 'C:/Users/demo/.purrdr/claude-usage/statusline.ps1'"

}

/// Windows 主機的 Claude Code slash 清單探索(#68)。
@Suite("Windows 主機的 slash 清單探索")
struct WindowsSlashDiscoveryTests {
    static let stub = WindowsHostScriptsTests.stub
    static let plugin = #"C:\Users\demo\.claude\plugins\cache\demo-market\demo-kit\1.0.0"#

}
