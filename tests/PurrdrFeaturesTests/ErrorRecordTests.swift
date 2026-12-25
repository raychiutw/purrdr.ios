import Foundation
import PurrdrCore
import Testing
@testable import PurrdrAgentFeatures

/// 操作記錄(#637):顯示給使用者的錯誤進診斷記錄。
@MainActor
struct ErrorRecordTests {
    private struct HostNamedError: Error { let host: String }

    @Test("開關打開才記錯誤、關閉不記")
    func recordsOnlyWhenEnabled() {
        let id = UUID()
        let on = HitchHarness(enabled: true)
        on.recorder.errorShown(instance: id, fingerprint: 1, descriptor: ErrorDescriptor(HerdrError.deadlineExceeded), area: "NewChat")
        #expect(on.sink.entries == [.error(ErrorRecord(
            category: "HerdrError", code: "deadlineExceeded", area: "NewChat", at: Date(timeIntervalSince1970: 1_800_000_000)))])

        let off = HitchHarness(enabled: false)
        off.recorder.errorShown(instance: id, fingerprint: 1, descriptor: ErrorDescriptor(HerdrError.deadlineExceeded), area: "NewChat")
        #expect(off.sink.entries.isEmpty)
    }

    @Test("記錄只有類別、錯誤碼、功能區與時間,含主機名稱與路徑的錯誤原文不會出現")
    func neverContainsMessageText() throws {
        let secret = "studio.tail1234.ts.net /Users/ray/secret"
        let errors: [any Error] = [
            HerdrError.noResponse(exitCode: 1, stderr: secret), HerdrError.herdr(code: "pane_not_found", message: secret),
            HostNamedError(host: secret), NSError(domain: "X", code: 7, userInfo: [NSLocalizedDescriptionKey: secret]),
        ]
        let harness = HitchHarness(enabled: true)
        for error in errors {
            harness.recorder.errorShown(instance: UUID(), fingerprint: 1, descriptor: ErrorDescriptor(error), area: "Test")
        }
        // 指紋(訊息的雜湊)也不寫進記錄。
        harness.recorder.errorShown(
            instance: UUID(), fingerprint: secret.hashValue,
            descriptor: DisplayedError(secret, category: "Test", code: "fixed").descriptor, area: "Test")
        let lines = harness.sink.entries.map(DiagnosticLogEncoder.line)
        #expect(lines.count == 5)
        for line in lines {
            #expect(!line.contains("studio"))
            #expect(!line.contains("/Users"))
            #expect(!line.contains("\(secret.hashValue)"))
            #expect(line.contains(#""kind":"error""#))
            #expect(line.contains(#""area":"Test""#))
        }
        #expect(try lines.element(at: 1).contains(#""code":"pane_not_found""#))
        #expect(try lines.element(at: 3).contains(#""code":"X:7""#))
    }

    @Test("同一個錯誤持續顯示只記一次,重繪不重複;內容換了或消失後再出現才再記")
    func recordsOncePerDisplay() {
        let harness = HitchHarness(enabled: true)
        let id = UUID()
        let descriptor = ErrorDescriptor(HerdrError.malformedResponse)
        harness.recorder.errorShown(instance: id, fingerprint: 42, descriptor: descriptor, area: "A")
        harness.recorder.errorShown(instance: id, fingerprint: 42, descriptor: descriptor, area: "A")
        #expect(harness.sink.entries.count == 1)
        harness.recorder.errorShown(instance: id, fingerprint: 43, descriptor: descriptor, area: "A")
        #expect(harness.sink.entries.count == 2)
        harness.recorder.errorHidden(instance: id)
        harness.recorder.errorShown(instance: id, fingerprint: 43, descriptor: descriptor, area: "A")
        #expect(harness.sink.entries.count == 3)
    }

    @Test("閃退不論開關都記;開關偏好沿用既有 key")
    func crashAlwaysRecordedAndPreferenceKeyKept() {
        #expect(HitchLogSettings.enabledKey == "diagnostics.hitchLog")
        let off = HitchHarness(enabled: false)
        #expect(!off.recorder.isEnabled)
        off.recorder.recordCrash(CrashRecord(
            timestamp: Date(timeIntervalSince1970: 1), name: "N", reasonHash: "R", environment: .unknown))
        #expect(off.sink.entries.count == 1)
    }

    @Test("聊天列表定位意圖轉變(#1281)只記類別與原因,開關關閉不記")
    func positioningTransitionRecordedOnlyWhenEnabled() throws {
        let on = HitchHarness(enabled: true)
        on.recorder.positioningChanged(from: "following", to: "reading", cause: "userScrolled")
        #expect(on.sink.entries == [.event(DiagnosticEventRecord(
            at: Date(timeIntervalSince1970: 1_800_000_000), category: "positioning", code: "userScrolled", reason: "following>reading"))])
        let line = try on.sink.entries.map(DiagnosticLogEncoder.line).element(at: 0)
        #expect(line.contains(#""category":"positioning""#))
        #expect(line.contains(#""reason":"following>reading""#))

        let off = HitchHarness(enabled: false)
        off.recorder.positioningChanged(from: "reading", to: "following", cause: "jumpToLatest")
        #expect(off.sink.entries.isEmpty)
    }
}

/// 畫面 model 保留的錯誤值(#637):顯示文字與記錄用的類別、錯誤碼出自同一個值。
struct DisplayedErrorTests {
    private static let secret = "studio.tail1234.ts.net /Users/ray/secret ghp_token"

    /// 每一種錯誤型別對應的類別與錯誤碼(帶關聯值的只取 case 名稱,herdr 的 code 例外)。
    @Test("每種錯誤型別對應的類別與錯誤碼", arguments: [
        (HostServiceError.paneChanged as any Error, "HostServiceError", "paneChanged"),
        (HostServiceError.hostServiceUpdateRequired(.tabRename, installedVersion: "0.1.0") as any Error, "HostServiceError", "hostServiceUpdateRequired"),
        (HerdrError.herdr(code: "pane_not_found", message: secret) as any Error, "HerdrError", "pane_not_found"),
        (HerdrError.deadlineExceeded as any Error, "HerdrError", "deadlineExceeded"),
        (SSHConnectionError.timedOut as any Error, "SSHConnectionError", "timedOut"),
        (SSHKeyImportError.rsaNotSupported as any Error, "SSHKeyImportError", "rsaNotSupported"),
        (QueuedPrompt.Problem.expired as any Error, "QueuedPrompt.Problem", "expired"),
        (EchoFailure.noResponse as any Error, "EchoFailure", "noResponse"),
        (NSError(domain: "X", code: 7, userInfo: [NSLocalizedDescriptionKey: secret]) as any Error, "NSError", "X:7"),
    ])
    func descriptorTable(error: any Error, category: String, code: String) {
        let shown = DisplayedError(error: error)
        #expect(shown.descriptor == ErrorDescriptor(category: category, code: code))
        #expect(shown.descriptor == ErrorDescriptor(error))
        #expect(!shown.descriptor.category.contains("studio"))
        #expect(!shown.descriptor.code.contains("/Users"))
    }

    @Test("控制切換失敗的描述:類別是 ControlSwitch,錯誤碼只有控制種類與原因,不含目標值")
    func controlSwitchDescriptor() {
        let failure = ControlSwitchFailure(control: .permissionMode, target: "plan", kind: .waitingForAnswer)
        #expect(failure.errorDescriptor == ErrorDescriptor(category: "ControlSwitch", code: "permission_mode.waitingForAnswer"))
        #expect(!failure.errorDescriptor.code.contains("plan"))
    }

    @Test("說明文字與描述是同一個值產生的;說明含主機名稱時描述仍不含")
    func textAndDescriptorTravelTogether() {
        let shown = DisplayedError(Self.secret, error: HerdrError.herdr(code: "folder_not_found", message: Self.secret))
        #expect(shown.text == Self.secret)
        #expect(shown.descriptor.code == "folder_not_found")
        #expect("\(shown.descriptor)".contains("studio") == false)
        #expect("\(shown.descriptor)".contains("ghp_") == false)
    }

    @Test("沒有 Swift 錯誤的情境用明確的領域類別,不再有 Message / unspecified")
    func domainCategories() {
        let shown = DisplayedError("text", category: "SendWhenDone", code: "sessionUnknown")
        #expect(shown.descriptor == ErrorDescriptor(category: "SendWhenDone", code: "sessionUnknown"))
    }

    @Test("畫面 model 的錯誤帶真正的類別與碼")
    @MainActor
    func modelsKeepRealErrors() {
        let actions = WorkspaceActionsModel.displayed(for: HerdrError.herdr(code: "workspace_group_close_required", message: Self.secret))
        #expect(actions.descriptor == ErrorDescriptor(category: "HerdrError", code: "workspace_group_close_required"))
        #expect(actions.text == WorkspaceActionsModel.groupCloseRequiredMessage)
    }
}

/// 原始碼守門(#637):`ErrorLabel(` 呼叫一律帶 `error:`,不靠顯示字串反查。
struct ErrorLabelCallSiteTests {
    @Test("ErrorLabel 的每個呼叫都帶 error:")
    func everyCallCarriesError() throws {
        let enumerator = try #require(FileManager.default.enumerator(at: SourceScan.Target.features.folder, includingPropertiesForKeys: nil))
        var violations: [String] = []
        var calls = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" && url.lastPathComponent != "ErrorLabel.swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            // 沒有呼叫的檔案(絕大多數)直接略過;搜尋用 NSString(UTF-16)——對整個 String 用 Character 搜尋,
            // Debug 建置下掃完整個 features 要十幾秒,佔住 cooperative 執行緒(同 #1478)。
            let nsText = text as NSString
            guard nsText.range(of: "ErrorLabel(").location != NSNotFound else { continue }
            var search = text.startIndex..<text.endIndex
            func nextCall() -> Range<String.Index>? {
                let found = nsText.range(of: "ErrorLabel(", range: NSRange(search, in: text))
                return found.location == NSNotFound ? nil : Range(found, in: text)
            }
            while let range = nextCall() {
                search = range.upperBound..<text.endIndex
                if range.lowerBound > text.startIndex, text[text.index(before: range.lowerBound)].isLetter { continue }
                var depth = 1
                var index = range.upperBound
                while index < text.endIndex, depth > 0 {
                    if text[index] == "(" { depth += 1 } else if text[index] == ")" { depth -= 1 }
                    index = text.index(after: index)
                }
                calls += 1
                let call = String(text[range.upperBound..<index])
                if !call.contains("error:") {
                    let line = text[..<range.lowerBound].filter { $0 == "\n" }.count + 1
                    violations.append("\(url.lastPathComponent):\(line)")
                }
            }
        }
        #expect(calls >= 20, "沒掃到呼叫,守門失效")
        #expect(violations.isEmpty, "ErrorLabel 要帶 error:(DisplayedError.descriptor 或錯誤值):\n\(violations.joined(separator: "\n"))")
    }

    @Test("說明文字反查機制已移除")
    func registryIsGone() throws {
        let agentFeatures = SourceScan.Target.features.folder.deletingLastPathComponent().appendingPathComponent("PurrdrAgentFeatures")
        let enumerator = try #require(FileManager.default.enumerator(at: agentFeatures, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            #expect(!(try String(contentsOf: url, encoding: .utf8)).contains("ErrorMessageRegistry"), "\(url.lastPathComponent)")
        }
    }
}
