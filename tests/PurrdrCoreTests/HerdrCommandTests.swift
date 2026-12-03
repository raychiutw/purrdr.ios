import PurrdrCore
import Testing

/// 主機指令建構(行為規格 §3.2)。herdr 的 wire 已由主機服務處理(#783);bridge 指令只剩 Demo 主機、
/// Windows 方言與測試替身用,字串規則照舊守住。
@Suite("herdr 主機指令")
struct HerdrCommandTests {
    @Test("bridge 指令前綴 PATH,herdr 路徑以單引號引起來")
    func bridgeCommandPrefixesPathAndQuotesHerdr() {
        #expect(HerdrCommand.bridge() ==
            #"PATH="$HOME/.local/bin:$HOME/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH" 'herdr' remote-api-bridge"#)
        #expect(HerdrCommand.bridge(HerdrInstallation(path: "/opt/my herdr/it's")) ==
            #"PATH="$HOME/.local/bin:$HOME/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH" '/opt/my herdr/it'"'"'s' remote-api-bridge"#)
        // 引號內的 `~` 不會展開(exit 127):只把開頭的 `~/` 換成家目錄。
        #expect(HerdrCommand.bridge(HerdrInstallation(path: "~/.local/bin/herdr")).hasSuffix(#" "$HOME"/'.local/bin/herdr' remote-api-bridge"#))
    }
}
