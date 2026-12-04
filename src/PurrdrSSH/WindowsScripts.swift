import Foundation
import PurrdrCore

/// Windows 主機的 PowerShell 腳本(行為規格 §11.2):與 POSIX 版本(`HostFileScript`)**輸出格式與 exit code 相同**,
/// client 的解析不分主機。主機上的操作都改走主機服務(#783),這裡只剩還原舊版 app 加過的公鑰(`AuthorizedKeyInstaller`)
/// 用的主機檔案讀寫與 stdin stub 的自我時限。
///
/// 通則：
/// - 參數放在開頭的 `$a=@('…',…)`(PowerShell 引號),不拼進腳本本體。
/// - 輸出一律經 `[Console]::OpenStandardOutput()`(`PWrite`)以 UTF-8 bytes 寫出、換行是 `\n`:不經 PowerShell 管線
///   (會轉碼、會加 `\r\n`)。檔案以 bytes 讀，游標是 byte 數。
/// - 家目錄是 `%USERPROFILE%`;檔案以 `FileShare.ReadWrite|Delete` 開(agent 正在寫的檔案也讀得到)。
/// - exit code 與 POSIX 相同:`3` 缺席、`4` 資料夾不可搜尋、`5` 檔案不可讀、`6` 有歧義、`7` 只有壓縮檔。
enum WindowsScripts {
    static func arguments(_ values: [String]) -> String {
        "$a=@(" + values.map(PowerShell.quote).joined(separator: ",") + ")"
    }

    /// 所有腳本共用的開頭：不印進度(否則 PowerShell 把它序列化成 CLIXML 寫到 stderr)、錯誤即停、UTF-8 輸出。
    static let prelude = #"""
        $ProgressPreference='SilentlyContinue'
        $ErrorActionPreference='Stop'
        $u=New-Object Text.UTF8Encoding $false
        [Console]::OutputEncoding=$u
        $o=[Console]::OpenStandardOutput()
        function PWrite([string]$s){$b=$u.GetBytes($s);$o.Write($b,0,$b.Length)}
        """#

    // MARK: - 共用的讀檔函式

    /// 讀檔的共用函式。函式一律以 `P` 開頭:PowerShell 的 alias 優先於函式,短名稱會撞到內建 alias
    /// (`ls` 是 Get-ChildItem,`rd` 甚至是 Remove-Item)。
    ///
    /// - `POpen`:以 `FileShare.ReadWrite|Delete` 開檔(別的程式正在寫的檔案也讀得到)。
    /// - `PRead`:從 `$s` 讀 `$n` bytes(檔案較短時讀到結尾)。
    static let readFunctions = #"""
        function POpen([string]$f){[IO.File]::Open($f,'Open','Read','ReadWrite,Delete')}
        function PRead($h,[long]$s,[long]$n){$b=New-Object byte[] $n;[void]$h.Seek($s,'Begin');$t=0;while($t -lt $n){$r=$h.Read($b,$t,$n-$t);if($r -le 0){break};$t+=$r};if($t -lt $n){$c=New-Object byte[] $t;[Array]::Copy($b,$c,$t);$b=$c};,$b}
        """#

    /// 一次性腳本的自我時限(#92),`seconds` 秒後結束。背景 runspace 到 `$purrdrLimit.At` 就刪掉登記在
    /// `$purrdrLimit.Files` 的暫存檔(開檔要允許 `Delete` 共用)、以 124 結束整個 PowerShell;主執行緒卡在讀 stdin 也有效。
    static func limit(seconds: Int) -> String {
        limit(secondsExpression: String(seconds))
    }

    private static func limit(secondsExpression: String) -> String {
        "$purrdrSeconds=\(secondsExpression);" + limitWatcher
    }

    /// 時限的監看 runspace(`$purrdrSeconds` 已設好)。
    static let limitWatcher = "$purrdrLimit=[hashtable]::Synchronized(@{At=[DateTime]::UtcNow.AddSeconds($purrdrSeconds);Files=@()});$purrdrState=[Management.Automation.Runspaces.InitialSessionState]::Create();$purrdrState.LanguageMode='FullLanguage';$purrdrSpace=[runspacefactory]::CreateRunspace($purrdrState);$purrdrSpace.Open();$purrdrSpace.SessionStateProxy.SetVariable('limit',$purrdrLimit);$purrdrWatch=[PowerShell]::Create();$purrdrWatch.Runspace=$purrdrSpace;[void]$purrdrWatch.AddScript('while([DateTime]::UtcNow -lt $limit.At){[Threading.Thread]::Sleep(200)};foreach($file in $limit.Files){try{[IO.File]::Delete($file)}catch{}};[Environment]::Exit(\(HostScriptTimeLimit.exitCode))').BeginInvoke()"

    /// 把 stdin 開成 `$stdin`:以 console stream 的原始 handle 建 `FileStream`(經 sshd 時直接讀 console stream,
    /// 超過約 128 KiB 就永遠不返回，#77);取不到 handle 時退回 console stream。上傳與 `WindowsCommand.stdinStub` 共用。
    static let openStdin = "$stdin=[Console]::OpenStandardInput();try{$stdin=New-Object IO.FileStream($stdin.GetType().GetField('_handle',[Reflection.BindingFlags]'NonPublic,Instance').GetValue($stdin),[IO.FileAccess]::Read,1,$false)}catch{}"

    // MARK: - 主機檔案(#68;只剩還原公鑰用的讀與 compare-and-swap 寫)

    /// 與 `HostFileScript` 相同的輸出格式與 exit code。家目錄是 `%USERPROFILE%`,相對路徑的 `/` 換成 `\`。
    ///
    /// - 版本是「內容的 SHA-256:大小」(POSIX 版是 `cksum`):只在同一台主機上比對讀取前後，格式不必相同。
    /// - 跟隨 symlink(`PResolve`,最多 40 層;PowerShell 5.1 的 `Item.Target`)。
    /// - 寫入：同資料夾的暫存檔，覆寫既有檔案用 `File.Replace`(保留原檔的 ACL 與屬性),新檔用 `File.Move`。
    /// - `rmtree` 用 `Directory.Delete(…, true)`:不跟進 junction／symlink 刪到外面(PowerShell 5.1 的
    ///   `Remove-Item -Recurse` 會)。
    /// - 可執行旗標在 Windows 沒有意義，忽略。
    static let hostFileFunctions = #"""
        function PPath([string]$r){Join-Path $env:USERPROFILE $r.Replace('/','\')}
        function PResolve([string]$p){$n=0;while($n -lt 40){$i=Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue;if(-not $i -or -not ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not $i.Target){break};$t=@($i.Target)[0];if(-not [IO.Path]::IsPathRooted($t)){$t=Join-Path ([IO.Path]::GetDirectoryName($p)) $t};$p=$t;$n++};$p}
        function PHashOf([byte[]]$b){(-join ([Security.Cryptography.SHA256]::Create().ComputeHash($b)|%{$_.ToString('x2')}))+':'+$b.Length}
        function PBytes([string]$p){$h=POpen $p;try{$b=PRead $h 0 $h.Length}finally{$h.Close()};,$b}
        function PExit([string]$s,[int]$c){PWrite $s;$o.Flush();exit $c}
        function PAbort($e,[int]$c){[Console]::Error.Write("$($e.Exception.Message)");$o.Flush();exit $c}
        """#

    static func hostFiles(_ body: String, arguments values: [String]) -> String {
        [prelude, arguments(values), readFunctions, hostFileFunctions, body].joined(separator: "\n")
    }

    /// `HostFileScript.read`:輸出多一行 `home <家目錄>`(`/` 分隔),讓 client 知道是 Windows 與家目錄在哪。
    static let hostFileRead = hostFileReadPrelude + #"""
        for($i=0;$i -lt $a.Count;$i++){PReadOne $a[$i] $i '-'}
        $o.Flush()
        """#

    /// 讀取共用：開頭三行，與讀一個檔案的 `PReadOne <路徑> <序號> <已知版本>`。
    private static let hostFileReadPrelude = hostFileReadFunctions + #"""
        PHeader

        """#

    /// 讀取的共用函式：開頭三行 `PHeader` 與 `PReadOne`。
    private static let hostFileReadFunctions = #"""
        function PHeader{PWrite "purrdr-files 1`nuser $env:USERNAME`nhome $($env:USERPROFILE.Replace('\','/'))`n"}
        function PReadOne([string]$r,[int]$i,[string]$k){
        $p=PResolve (PPath $r)
        if([IO.File]::Exists($p)){
        try{$h=POpen $p}catch{PWrite "unreadable $i`n";return}
        if($h.Length -gt 1048576){$h.Close();PWrite "toolarge $i`n";return}
        try{$b=PRead $h 0 $h.Length}catch{$h.Close();PWrite "unreadable $i`n";return};$h.Close()
        $v=PHashOf $b
        if($v -ceq $k){PWrite "unchanged $i`n";return}
        PWrite "file $i $v $($b.Length)`n";$o.Write($b,0,$b.Length);PWrite "`n"
        }elseif([IO.Directory]::Exists($p)){PWrite "other $i`n"}
        elseif([IO.Directory]::Exists([IO.Path]::GetDirectoryName($p))){PWrite "missing $i`n"}
        else{PWrite "nodir $i`n"}
        }

        """#

    /// `HostFileScript.apply`:先檢查全部(不符 → `changed <路徑>` exit 3;資料夾不存在 → `nodir <路徑>` exit 4),
    /// 全部符合才依序寫。
    static let hostFileApply = #"""
        $made=@()
        for($i=0;$i+4 -lt $a.Count;$i+=5){
        $k=$a[$i];$r=$a[$i+1];$e=$a[$i+2]
        if($k -ceq 'rmtree' -or $k -ceq 'rmdir'){continue}
        $q=PPath $r
        if($k -ceq 'mkdir'){if(Get-Item -LiteralPath $q -Force -ErrorAction SilentlyContinue){PExit "changed $r`n" 3};$made+=$q;continue}
        $p=PResolve $q
        if($e -ceq 'missing'){if(Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue){PExit "changed $r`n" 3}}
        elseif($e -cne 'any'){if(-not [IO.File]::Exists($p)){PExit "changed $r`n" 3};try{$b=PBytes $p}catch{PExit "changed $r`n" 3};if((PHashOf $b) -cne $e){PExit "changed $r`n" 3}}
        if($k -ceq 'put' -and -not $r.StartsWith('.purrdr/')){$d=[IO.Path]::GetDirectoryName($p);if(-not [IO.Directory]::Exists($d) -and -not ($made -contains $d)){PExit "nodir $r`n" 4}}
        }
        for($i=0;$i+4 -lt $a.Count;$i+=5){
        $k=$a[$i];$r=$a[$i+1];$x=$a[$i+3];$q=PPath $r
        switch -CaseSensitive($k){
        'put'{
        $p=PResolve $q;$d=[IO.Path]::GetDirectoryName($p)
        try{[void][IO.Directory]::CreateDirectory($d)}catch{PAbort $_ 71}
        try{$b=[Convert]::FromBase64String($x)}catch{PAbort $_ 72}
        $t=Join-Path $d ('.purrdr-tmp.'+[Guid]::NewGuid().ToString('N'))
        try{[IO.File]::WriteAllBytes($t,$b);if([IO.File]::Exists($p)){[void][IO.File]::Replace($t,$p,[NullString]::Value)}else{[IO.File]::Move($t,$p)}}catch{$f=$_;if([IO.File]::Exists($t)){[IO.File]::Delete($t)};PAbort $f 71}
        }
        'del'{$p=PResolve $q;try{if([IO.File]::Exists($p)){[IO.File]::Delete($p)}}catch{PAbort $_ 71}}
        'rmtree'{
        if(-not $r.StartsWith('.purrdr/') -or $r.Length -le 8){exit 64}
        try{if([IO.Directory]::Exists($q)){[IO.Directory]::Delete($q,$true)}}catch{PAbort $_ 71}
        $w=PPath '.purrdr';try{if([IO.Directory]::Exists($w) -and @([IO.Directory]::GetFileSystemEntries($w)).Count -eq 0){[IO.Directory]::Delete($w)}}catch{}
        }
        'mkdir'{try{[void][IO.Directory]::CreateDirectory($q)}catch{PAbort $_ 71}}
        'rmdir'{try{if([IO.Directory]::Exists($q) -and @([IO.Directory]::GetFileSystemEntries($q)).Count -eq 0){[IO.Directory]::Delete($q)}}catch{}}
        }
        }
        $o.Flush()
        """#
}
