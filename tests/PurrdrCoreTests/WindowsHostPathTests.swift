import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Windows 主機回報的路徑是 `C:\…`(行為規格 §11.1「檔案路徑一律以 `/` 開頭驗證 → 依主機 OS 驗證」)。
/// 驗證規則不變(絕對路徑、沒有 `..` 段、沒有換行),只是兩種寫法都認。
@Suite("Windows 主機的路徑")
struct WindowsHostPathTests {
    @Test("subagent 的 session 資料夾：Windows 路徑去掉 \\subagents\\ 之後的部分")
    func sessionFolder() {
        #expect(ClaudeTranscript.sessionFolder(ofTranscript: #"C:\Users\demo\.claude\projects\C--work\abc\subagents\agent-1.jsonl"#)
            == #"C:\Users\demo\.claude\projects\C--work\abc"#)
        #expect(ClaudeTranscript.sessionFolder(ofTranscript: #"C:\Users\demo\.claude\projects\C--work\abc.jsonl"#)
            == #"C:\Users\demo\.claude\projects\C--work\abc"#)
    }

    @Test("prompt 裡的 Windows 上傳路徑(使用者名稱可以有空白)認成圖片")
    func uploadedImageInPrompt() {
        let path = #"C:\Users\Demo User\.purrdr\uploads\m3x-abc.jpg"#
        let extracted = UploadedImages.extract(from: "看這張\n\n" + path)
        #expect(extracted.text == "看這張")
        #expect(extracted.paths == [path])
    }

    @Test("Claude 在 Windows 主機上的資料夾信任：以真實畫面為底，只把資料夾換成 C:\\Users\\demo\\weather-app")
    func trustPromptOnWindows() throws {
        let screen = PaneScreens.text("claude-trust").replacingOccurrences(of: "/Users/demo/weather-app", with: #"C:\Users\demo\weather-app"#)
        let prompt = try #require(BlockedPromptParser.parse(screen: screen, agentKind: "claude"))

        #expect(prompt.question == #"Trust C:\Users\demo\weather-app? Claude Code will be able to read, edit, and run files there."#)
    }

    @Test("路徑最後一段(資料夾名稱、workspace 名稱):Windows 路徑以 \\ 分段")
    func lastComponent() {
        #expect(HostPathSyntax.lastComponent(#"C:\Users\demo\weather-app"#) == "weather-app")
        #expect(HostPathSyntax.lastComponent("/Users/demo/weather-app") == "weather-app")
        #expect(HostPathSyntax.lastComponent(#"/Users/demo/a\b"#) == #"a\b"#)
    }

    @Test("去掉結尾的分隔符號：/ 與 \\ 都算，根目錄 / 保留")
    func trimmingTrailingSeparator() {
        #expect(HostPathSyntax.trimmingTrailingSeparator("/Users/demo/") == "/Users/demo")
        #expect(HostPathSyntax.trimmingTrailingSeparator(#"C:\Users\demo\"#) == #"C:\Users\demo"#)
        #expect(HostPathSyntax.trimmingTrailingSeparator("/Users/demo") == "/Users/demo")
        #expect(HostPathSyntax.trimmingTrailingSeparator("/") == "/")
    }
}
