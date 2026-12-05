import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Windows 主機的主機腳本(#26,行為規格 §11.2):上傳與資料夾已改走主機服務(#783),對話紀錄也是。
///
/// 腳本本身(PowerShell)只能在真的 Windows 上執行，行為由 `WindowsRealHostIntegrationTests` 驗證;這裡守的是
/// 通道層的約定：命令列長度、參數怎麼帶、stdin 怎麼用(不靠 EOF),以及 client 對 Windows 輸出的解析。
@Suite("Windows 主機的主機腳本")
struct WindowsHostScriptsTests {
    /// 唯讀腳本的 stub(手寫的預期值):從 stdin 一行一行讀到結束標記才執行，不等 EOF。
    /// stdin 以原始 handle 建 `FileStream` 讀(#77:經 sshd 時 console stream 讀超過約 128 KiB 會卡住);取不到 handle 時退回 console stream。
    /// 自我時限(#92):30 秒內沒讀到結束標記就 exit 124,讀到後腳本本體另有 120 秒;EOF 前沒讀到結束標記 exit 74(#735)。
    static let stub = PowerShell.encodedCommand(
        #"$ProgressPreference='SilentlyContinue';$purrdrSeconds=30;$purrdrLimit=[hashtable]::Synchronized(@{At=[DateTime]::UtcNow.AddSeconds($purrdrSeconds);Files=@()});$purrdrState=[Management.Automation.Runspaces.InitialSessionState]::Create();$purrdrState.LanguageMode='FullLanguage';$purrdrSpace=[runspacefactory]::CreateRunspace($purrdrState);$purrdrSpace.Open();$purrdrSpace.SessionStateProxy.SetVariable('limit',$purrdrLimit);$purrdrWatch=[PowerShell]::Create();$purrdrWatch.Runspace=$purrdrSpace;[void]$purrdrWatch.AddScript('while([DateTime]::UtcNow -lt $limit.At){[Threading.Thread]::Sleep(200)};foreach($file in $limit.Files){try{[IO.File]::Delete($file)}catch{}};[Environment]::Exit(124)').BeginInvoke();$stdin=[Console]::OpenStandardInput();try{$stdin=New-Object IO.FileStream($stdin.GetType().GetField('_handle',[Reflection.BindingFlags]'NonPublic,Instance').GetValue($stdin),[IO.FileAccess]::Read,1,$false)}catch{};$s=New-Object IO.StreamReader($stdin,(New-Object Text.UTF8Encoding $false));$b=New-Object Text.StringBuilder;$done=$false;while(($l=$s.ReadLine()) -ne $null){if($l -eq '#purrdr-end-of-script'){$done=$true;break};[void]$b.AppendLine($l)};if(-not $done){exit 74};$purrdrLimit.At=[DateTime]::UtcNow.AddSeconds(120);iex $b.ToString()"#)
}

/// 不管指令是什麼都回同一個回應的主機(指令內容由測試事後檢查)。
actor CapturingHost: HostChannel {
    let fake = FakeHost()
    private let reply: FakeReply

    init(reply: FakeReply) {
        self.reply = reply
    }

    func execute(_ command: String) async throws -> any ExecSession {
        await fake.expect(command, reply: reply)
        return try await fake.execute(command)
    }

    func openPTY(_ request: PTYRequest) async throws -> any PTYSession { try await fake.openPTY(request) }
}
