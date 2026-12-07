import Foundation
import Testing

/// String Catalog(`src/App/Purrdr/Localizable.xcstrings`)的完整性(#32)。
///
/// 英文是開發語言(key 就是英文原文);每個要翻譯的字串都要有繁體中文(台灣用語，詞彙依 GLOSSARY.md)。
/// 「程式碼裡的每個字串都在 catalog 裡」由 `scripts/strings.sh check` 以編譯器抽出的字串檢查(CI 也跑)。
@Suite("String Catalog")
struct StringCatalogTests {
    static let catalogURL = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "src/App/Purrdr/Localizable.xcstrings")

    struct Entry {
        var key: String
        var shouldTranslate: Bool
        /// zh-Hant 的所有字串(含複數變化);沒有翻譯時是空陣列。
        var chinese: [String]
        var chineseStates: [String]
    }

    static func entries() throws -> [Entry] {
        let data = try Data(contentsOf: catalogURL)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["sourceLanguage"] as? String == "en")
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        return strings.map { key, value in
            var texts: [String] = []
            var states: [String] = []
            let localization = (value["localizations"] as? [String: Any])?["zh-Hant"] as? [String: Any]
            collectUnits(localization, into: &texts, states: &states)
            return Entry(
                key: key, shouldTranslate: value["shouldTranslate"] as? Bool ?? true, chinese: texts, chineseStates: states
            )
        }
    }

    /// 收集 stringUnit(含 variations 裡的複數／裝置變化)。
    static func collectUnits(_ node: [String: Any]?, into texts: inout [String], states: inout [String]) {
        guard let node else { return }
        if let unit = node["stringUnit"] as? [String: Any] {
            texts.append(unit["value"] as? String ?? "")
            states.append(unit["state"] as? String ?? "")
        }
        for case let child as [String: Any] in (node["variations"] as? [String: Any])?.values.map({ $0 }) ?? [] {
            for case let variation as [String: Any] in child.values {
                collectUnits(variation, into: &texts, states: &states)
            }
        }
    }

    /// printf 格式符(`%@`、`%lld`、`%1$@`…),依出現順序。
    static func specifiers(_ text: String) -> [String] {
        let pattern = /%(?:\d+\$)?(?:ll|l|h)?[@dDuUxXoOfeEgGcCsSpaA]/
        return text.matches(of: pattern).map { String($0.output) }.filter { $0 != "%%" }
    }

    @Test("catalog 存在且至少有設定頁的字串")
    func catalogExists() throws {
        let keys = Set(try Self.entries().map(\.key))
        #expect(keys.contains("Appearance"))
        #expect(keys.contains("Rate Purrdr"))
    }

    @Test("每個要翻譯的字串都有繁體中文，狀態是 translated")
    func everyStringHasTraditionalChinese() throws {
        for entry in try Self.entries() where entry.shouldTranslate {
            #expect(!entry.chinese.isEmpty, "「\(entry.key)」沒有繁體中文")
            #expect(entry.chinese.allSatisfy { !$0.isEmpty }, "「\(entry.key)」有空白的繁體中文")
            #expect(entry.chineseStates.allSatisfy { $0 == "translated" }, "「\(entry.key)」的繁體中文不是 translated")
        }
    }

    @Test("繁體中文的格式符與英文相同(數量與型別)")
    func formatSpecifiersMatch() throws {
        for entry in try Self.entries() where entry.shouldTranslate {
            let english = Self.specifiers(entry.key).map { $0.replacing(/\d+\$/, with: "") }.sorted()
            for chinese in entry.chinese {
                let translated = Self.specifiers(chinese).map { $0.replacing(/\d+\$/, with: "") }.sorted()
                #expect(translated == english, "「\(entry.key)」→「\(chinese)」格式符不同")
            }
        }
    }

    /// GLOSSARY.md 的「避免」用詞，以及常見的中國大陸用語(台灣用語為準)。
    static let avoidedWords = [
        "伺服器", "機器", "帳戶", "授權碼", "會話",
        "信息", "默認", "設置", "文件夾", "屏幕", "軟件", "網絡", "登錄", "用戶", "視頻", "粘貼", "復制", "鏈接",
        "連線助理",
    ]

    @Test("繁體中文不用 GLOSSARY 避免的詞與中國大陸用語")
    func usesGlossaryTerms() throws {
        for entry in try Self.entries() {
            for chinese in entry.chinese {
                for word in Self.avoidedWords {
                    #expect(!chinese.contains(word), "「\(entry.key)」→「\(chinese)」用了「\(word)」")
                }
            }
        }
    }

    /// 對話頂列的終端機按鈕(#844,取代「⋯」選單的 Pane Terminal)繁中顯示「終端機」。
    @Test("頂列終端機按鈕的 Terminal 繁中稱終端機")
    func terminalButtonIsCalledTerminal() throws {
        let entry = try #require(try Self.entries().first { $0.key == "Terminal" })
        #expect(entry.chinese == ["終端機"])
    }

    /// 畫面文字一律稱「主機」(2026-11-22 使用者決定,取代 2026-11-21 的「電腦」,#394):繁中不留「電腦」「使用者名稱」(欄位稱「帳號」)。
    /// 英文鍵值不變。
    @Test("繁體中文畫面文字不用「電腦」「使用者名稱」(畫面稱主機、帳號)")
    func chineseUsesHostAndAccountWording() throws {
        for entry in try Self.entries() {
            for chinese in entry.chinese {
                for word in ["電腦", "使用者名稱"] {
                    #expect(!chinese.contains(word), "「\(entry.key)」→「\(chinese)」用了「\(word)」，畫面請說主機／帳號")
                }
            }
        }
    }

    /// 內建備援的通知種類文字走 String Catalog(`String(localized:)`),不在 Swift 裡寫死繁中(ADR-0016:後台送來的 en／zh-Hant 文字是資料,不在此限)。
    @Test("通知種類的內建備援文字都在 catalog 有繁體中文")
    func builtInPushKindTextsAreInCatalog() throws {
        let entries = try Self.entries()
        let expected = [
            "Needs You": "需要你", "Finished": "完成", "May Be Stuck": "可能卡住", "Still Waiting for You": "仍在等你",
            "Host Service": "主機服務",
            "An agent is waiting for your answer or approval.": "Agent 在等你回答或核准。",
            "An agent finished its work.": "Agent 做完了。",
            "An agent seems to have stopped making progress.": "Agent 好像沒有進展了。",
            "A reminder when an agent has been waiting for you for a while.": "Agent 等你一陣子了,再提醒一次。",
            "Updates to the host service on this host.": "這台主機上的主機服務有更新。",
        ]
        for (key, chinese) in expected {
            let entry = try #require(entries.first { $0.key == key }, "catalog 沒有「\(key)」")
            #expect(entry.chinese == [chinese], "「\(key)」繁中不對")
        }
    }

    /// 守門:Swift 原始碼(非註解)不直接寫含「電腦」的字串——畫面文字一律經 String Catalog 稱「主機」。
    /// 允許清單:目前沒有(註解與文件不掃)。後台文字(`PushLocalizedText`)來自網路、不在原始碼裡,不會被這條擋到。
    @Test("原始碼不直接寫含「電腦」的字串(畫面稱主機)")
    func sourceCodeHasNoComputerWording() throws {
        let sources = Self.catalogURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var scanned = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            scanned += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//"), code.contains("電腦") else { continue }
                // 行尾註解之前的部分才算程式。
                let beforeComment = code.components(separatedBy: " // ").first ?? code
                #expect(!beforeComment.contains("電腦"), "\(url.lastPathComponent):\(index + 1) 字串含「電腦」,畫面請說主機")
            }
        }
        #expect(scanned > 50)
    }

    /// GLOSSARY「新增主機引導」:畫面上 OpenSSH 只稱「SSH」(#477),不叫「原生 SSH」或「內建 SSH」。
    @Test("繁體中文稱「SSH」,不用「原生 SSH」「內建 SSH」")
    func chineseCallsOpenSSHJustSSH() throws {
        for entry in try Self.entries() {
            for chinese in entry.chinese {
                #expect(!chinese.contains("內建 SSH") && !chinese.contains("原生 SSH"), "「\(entry.key)」→「\(chinese)」請改稱 SSH")
            }
            #expect(!entry.key.localizedCaseInsensitiveContains("built-in SSH") && !entry.key.localizedCaseInsensitiveContains("native SSH"),
                    "「\(entry.key)」英文請改稱 SSH")
        }
    }

    /// 繁體中文的標點用全形:中文字(含「」與全形括號)後面緊接半形 `,` `:` `?` `!` `;` 一律不行
    /// (數字裡的逗號、時間 0:00、格式符不受影響,因為前面不是中文字)。
    /// 下面是 0.58.0 之前 master 就有的舊字串(逐 key 允許,只降不升;改好就從清單刪掉),新字串不得再加。
    static let halfWidthPunctuationLegacyKeys: Set<String> = [
        "A member account unlocks Purrdr Plus, notifications from your agents, and a host list that syncs across iPhone, iPad, and Android.",
        "A reminder when an agent has been waiting for you for a while.",
        "Add a host to see its status, usage, and settings here.",
        "After removing it, this host can’t be used in Purrdr until you reinstall the host service.",
        "After you move it, the payment method and renewal date stay the same and future renewals go to this member. The original member loses Plus, and its notifications and host sync stop.",
        "Agents working now: %lld. They keep running, but Purrdr loses its connection to them.",
        "Already a member? Sign In",
        "Antigravity’s settings on this host are too large, so Purrdr won’t change them.",
        "Argument: %@",
        "Both members have an active subscription, and a member can only have one. Cancel one of them first, then try again. Nothing was changed.",
        "Both sign-in methods now sign in to the same member. Hosts and notification devices were combined.",
        "Can’t reach the host, so the mode can’t be changed.",
        "Can’t reach the host, so the model can’t be changed.",
        "Changing this agent’s model from Purrdr isn’t verified yet. Change it in its terminal.",
        "Claude Code was updating the notes at the same time. Nothing was changed; try again.",
        "Claude Code’s settings on this host are too large, so Purrdr won’t change them.",
        "Close tab “%@”?",
        "Close “%@”?",
        "Close. Continue in Account Later",
        "Confirm it’s you to change your member account.",
        "Couldn’t change which notifications this host sends: %@",
        "Couldn’t load your devices. Try again.",
        "Couldn’t notify Purrdr, so this device’s notification pairing may still be active. You can sign out anyway.",
        "Couldn’t open the effort settings. Go back and try again, or check the terminal.",
        "Couldn’t send: %@",
        "Couldn’t sign out that device. Try again.",
        "Couldn’t turn on notifications: %@",
        "Couldn’t typeset this formula: %@",
        "Couldn’t update muted chats on this host: %@",
        "Couldn’t update the host: %@",
        "Current: %@",
        "Delete Member?",
        "Discard this new chat?",
        "Discard your changes to this host?",
        "Double-tap and hold to show Workspace actions",
        "Ended on %@. Notifications and host sync have stopped. Your data is still there.",
        "Everything running in this tab will stop, including its agents. Chat history stays on the host.",
        "Files need an SSH connection. This host connects through the host service.",
        "First time here. We’ll set up Plus with you.",
        "Higher effort answers more thoroughly, but takes longer and uses your quota faster. Changes become the default for new sessions.",
        "Hosts: %lld",
        "If this email already belongs to a member, you’ll be signed in to that member.",
        "Install Codex Launcher?",
        "It’s under %@. After you move it, the payment method and renewal date stay the same and future renewals go to this member. The original member loses Plus, and its notifications and host sync stop.",
        "Join Beta?",
        "Keep at least one. To get none, turn off notifications for this host. Devices that get notifications are managed in your account.",
        "Members that both have an active subscription can’t be combined. Cancel one of them first.",
        "Not a member yet? Join",
        "Notifications and host sync belong to your Purrdr member account. Sign in first.",
        "Notifications and host sync have stopped. Your data is still there.",
        "Opens options to edit, reorder, or delete.",
        "Other devices here: %lld",
        "Pair with the Purrdr host service. Login Shell and Files aren’t available.",
        "Paused: this chat changed on the host. Edit or delete the first message to continue.",
        "Payment problem. Plus still works",
        "Plan usage needs host service %@ or later. Update the host service on the host.",
        "Purrdr can’t check your subscription right now. Try again when you’re online.",
        "Purrdr is still checking your account. Try again in a moment.",
        "Purrdr reads this host’s colors and adds a small note file, signed in as %@. It never changes your settings. Turning this off removes the file.",
        "Purrdr reads this host’s colors and adds a small note file. It never changes your settings. Turning this off removes the file.",
        "Queued message %lld: %@",
        "Queues your message and sends it when the agent is done.",
        "Remove %@?",
        "Remove the host service?",
        "Removed from this device, but the host couldn’t be reached, so the host service is still on it.",
        "Revoke “%@”?",
        "Scroll down to the latest message to read earlier ones again.",
        "Showing: %@",
        "Showing: All Hosts",
        "Sign Out?",
        "Sign out %@?",
        "Signing out another device means it has to sign in again. To sign out this device, use Sign Out on the account page.",
        "Signing out turns off notifications for this device and pauses host sync. Hosts and chats keep working — they don’t need a member account.",
        "Signing out turns off notifications for this device. Hosts and chats keep working — they don’t need a member account.",
        "Skip permission checks?",
        "Start in Auto mode?",
        "Subscribed through the App Store · Ends on %@. It won’t renew.",
        "Switch Back to Stable?",
        "Take Care of Your Subscription First",
        "Tap a device to rename it or turn off its notifications without signing it out. Turning off a device stops its notifications from every host, even if it’s lost.",
        "That message already left the queue. Refreshing the list.",
        "That sign-in method already belongs to another member. Combine the two members into one? Both methods will then sign in to the same member, and their hosts and notification devices are combined.",
        "The App Store couldn’t renew. Update your payment method by %@, or Plus will stop.",
        "The App Store couldn’t renew. Update your payment method, or Plus will stop.",
        "The agent is waiting for your reply. Answer first, then change the mode.",
        "The agent is waiting for your reply. Answer first, then change the model.",
        "The agent is working. Wait until it’s done to change the mode.",
        "The host won’t go back to an older version right away. It switches when a new stable version comes out.",
        "This account uses the same verified email as an existing member, so it now signs in to that member.",
        "This agent doesn’t support changing the model from Purrdr. Change it in its terminal.",
        "This chat isn’t ready yet, so the message can’t be queued. Try again in a moment.",
        "This device can only look. It can’t send or answer.",
        "This device is paired read-only, so it can’t change the mode.",
        "This device is paired read-only, so it can’t change the model.",
        "This device is paired read-only, so it can’t change the update channel.",
        "This device is paired read-only, so it can’t queue messages.",
        "This host came from another device. Enter its pairing code to use it here.",
        "This host turned off skipping permission checks, so nothing was started. Pick another permission mode. Only someone at the host can turn it back on.",
        "This host will get new versions earlier, but they may be less stable.",
        "This is the last tab in “%@”, so the workspace closes too. Everything running in it will stop, including its agents. Chat history stays on the host.",
        "This member already has a subscription, and a member can have only one. To move this one, cancel the other first and wait for its period to end.",
        "This only removes the host from Purrdr. The host itself and the agents on it aren’t affected. Anything Purrdr added for this device on the host is put back.",
        "This only removes the host from Purrdr. The host itself and the agents on it aren’t affected. Anything Purrdr added for this device on the host is put back.\nChoose “Remove Host and Host Service” to also remove the host service from the host. If the host can’t be reached, the host service stays on it.",
        "This request is too long for a Windows host.",
        "To see %@’s plan usage, turn on usage display for %@.",
        "Tried %lld times, but the screen doesn’t show %@ mode. Try again, or check the terminal.",
        "Update herdr?",
        "Update the Purrdr host service on the host to choose folders here. For now, type the folder’s location.",
        "Updated %@",
        "Usage: %@ %lld%%",
        "Usage: %@ %lld%% left",
        "Use mobile data?",
        "Video: %@",
        "We couldn’t find a member for this account. Do you want to join?",
        "What should the agent do?",
        "You have Purrdr Plus through Google Play. Deleting your member account doesn’t cancel it, and Google will keep charging you. Go to Google Play to cancel it first, then continue.",
        "You have Purrdr Plus through the App Store. Deleting your member account doesn’t cancel it, and Apple will keep charging you. Cancel the subscription first, then continue.",
        "You: %@",
        "Your member account, synced hosts, and notifications on all your devices will be deleted from the server. This can’t be undone.",
        "Your subscription has ended, so notifications and host sync are paused. Renew it from the Purrdr Plus card above.",
        "Your two old members were combined. Another subscription (%@) needs your attention: cancel it there to avoid paying twice.",
        "Allow camera access for Purrdr in Settings to scan the pairing QR code, or enter the address and pairing code yourself.",
        "Creates a git worktree on a new branch from “%@” and opens it as its own workspace, so its files aren’t shared with other chats in the same repo.",
        "Purrdr changes the Antigravity status line on %@ so it saves plan usage. You can turn it off and restore the original anytime.",
        "Purrdr changes the Claude Code status line on %@ so it saves plan usage. You can turn it off and restore the original anytime.",
        "Purrdr couldn’t be reached. You’re still signed in.",
        "Read, answer, and steer the coding agents that herdr runs on your host, and open a terminal into it, from your iPhone or iPad.",
        "Run this in Terminal on the host, signed in as %@. On a Mac, also turn on Remote Login in System Settings › General › Sharing.",
        "Subscribed through Google Play. Manage it in Google Play. To switch to the App Store, cancel in Google Play first and wait for the current period to end.",
        "The tab in “%@”. herdr on the host will be renamed too.",
        "This device is paired read-only. You can watch this pane but not type.",
        "This host has herdr %@. Purrdr needs %@ or later. Update herdr on the host, then test the connection again.",
        "This pane no longer has an agent. Your message wasn’t sent.",
        "This sends Control-C. Tool calls in progress may be interrupted.",
        "Today’s notifications are used up, including test notifications. Try again tomorrow.",
        "Use Antigravity once on %@, then pull down to refresh.",
        "Use Claude Code once on %@, then pull down to refresh.",
        "Your member account and its data were deleted. If you subscribed to Purrdr Plus, cancel it in Settings › Apple Account › Subscriptions so you aren’t charged again.",
    ]

    static func hasHalfWidthPunctuationAfterChinese(_ text: String) -> Bool {
        let halfWidth: Set<Character> = [",", ":", "?", "!", ";"]
        var previous: Character?
        var characters = Array(text)
        characters.append(" ")
        for (index, character) in characters.dropLast().enumerated() {
            if halfWidth.contains(character) {
                // 中文字後接半形標點;或英文字、數字、括號後的半形標點緊接中文(例:「Tailscale,用同一個…」)。
                if let previous, Self.isChinese(previous) { return true }
                if Self.isChinese(characters[index + 1]) { return true }
            }
            previous = character
        }
        return false
    }

    static func isChinese(_ character: Character) -> Bool {
        if "」』）".contains(character) { return true }
        guard let value = character.unicodeScalars.first?.value else { return false }
        return value >= 0x4E00 && value <= 0x9FFF
    }

    @Test("繁體中文標點用全形:中文字後、或緊接中文字前不用半形 , : ? ! ;(舊字串以允許清單保留,只降不升)")
    func chinesePunctuationIsFullWidth() throws {
        for entry in try Self.entries() where !Self.halfWidthPunctuationLegacyKeys.contains(entry.key) {
            for text in entry.chinese {
                #expect(
                    !Self.hasHalfWidthPunctuationAfterChinese(text),
                    "「\(entry.key)」的繁體中文「\(text)」有半形標點,請改成全形(，：？！；)"
                )
            }
        }
    }

    @Test("半形標點允許清單的每個 key 都還在 catalog 裡且仍違規(改好就刪)")
    func halfWidthPunctuationLegacyKeysStillViolate() throws {
        let entries = try Self.entries()
        let byKey = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0) })
        for key in Self.halfWidthPunctuationLegacyKeys {
            guard let entry = byKey[key] else {
                Issue.record("允許清單的「\(key)」已不在 catalog,請移除")
                continue
            }
            let violates = entry.chinese.contains { Self.hasHalfWidthPunctuationAfterChinese($0) }
            #expect(violates, "「\(key)」的繁體中文已改好,請從允許清單移除")
        }
    }

    /// 英文畫面文字維持 Host(GLOSSARY「用詞對應」):不用 computer 稱呼主機(大小寫都擋,#1079)。
    /// 指使用者自己的電腦(不是被連的主機)的語境才可保留,逐 key 列在允許清單,只降不升。
    static let ownComputerKeys: Set<String> = [
        // 請使用者在自己的電腦上執行 ssh-keygen 移除私鑰密碼。
        "This key has a passphrase, which isn’t supported. On your computer, run this, then paste the key again: ssh-keygen -p -N \"\" -f <key file>"
    ]

    @Test("英文畫面文字不用 computer 稱呼主機(自己電腦的語境以逐 key 允許清單保留)")
    func englishUsesHostWording() throws {
        for entry in try Self.entries() where !Self.ownComputerKeys.contains(entry.key) {
            #expect(!entry.key.localizedCaseInsensitiveContains("computer"), "「\(entry.key)」用了 computer,英文請說 host")
        }
    }

    @Test("computer 允許清單的每個 key 都還在 catalog 裡(用不到就刪)")
    func ownComputerKeysStillExist() throws {
        let keys = Set(try Self.entries().map(\.key))
        for key in Self.ownComputerKeys {
            #expect(keys.contains(key), "允許清單的「\(key)」已不在 catalog,請移除")
        }
    }

    /// 不該出現在一般使用者看得到的文字裡的技術細節(路徑、sshd、tailnet、Secure Enclave…);
    /// 要給使用者的指令請寫成獨立的可拷貝指令,不要夾在說明裡。
    static let technicalDetails = ["~/", "authorized_keys", "sshd", "tailnet", "Secure Enclave", "PATH", "keychain", "passphrase protect"]
    /// 只是輸入欄的範例文字，不是說明。
    static let technicalDetailExemptKeys: Set<String> = ["my-mac.tailnet.ts.net"]

    @Test("畫面說明不帶路徑、sshd、tailnet 等技術細節")
    func noTechnicalDetailsInExplanations() throws {
        for entry in try Self.entries() where !Self.technicalDetailExemptKeys.contains(entry.key) {
            for text in [entry.key] + entry.chinese {
                for word in Self.technicalDetails {
                    #expect(!text.contains(word), "「\(entry.key)」含技術細節「\(word)」")
                }
            }
        }
    }

    /// 帶數量、單數與複數寫法不同的字串:英文要有 plural 變化(`one`／`other`),不能寫「1 images」。
    static let pluralKeys = [
        "%lld Attachments", "%lld comments", "%lld files", "%lld devices", "%lld hosts", "%lld turns",
    ]

    @Test("帶數量的字串用 plural 變化，不寫死複數(1 images)")
    func countedStringsUsePlurals() throws {
        let data = try Data(contentsOf: Self.catalogURL)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        for key in Self.pluralKeys {
            let entry = try #require(strings[key], "catalog 沒有「\(key)」")
            let english = (entry["localizations"] as? [String: Any])?["en"] as? [String: Any]
            let plural = (english?["variations"] as? [String: Any])?["plural"] as? [String: Any]
            #expect(plural?["one"] != nil && plural?["other"] != nil, "「\(key)」沒有英文的 one／other 複數變化")
        }
    }
}
