"""Windows 主機大設定檔(約 52 KB 的 `~/.claude/settings.json`)的安裝與還原(#789 故事 8)。

要在 Windows 主機本機跑(家目錄是 %TEMP% 裡的暫存資料夾，不碰真正的 `~/.claude`)。

做法:Swift 端(`windows-large-settings-driver.swift`,在 WSL Docker 的 swift 容器裡跑)執行 app 真正的
`ClaudePlanUsageHost` → `ReversibleHostWrite` → `HostFiles` → `WindowsHostChannel`,把 app 實際送出的 stub 指令與 stdin 腳本
經檔案橋交給這支 Python;Python 在真的 PowerShell(經 `ssh` 連本機,或 `PURRDR_WINDOWS_LOCAL=1` 直接啟動)執行，把輸出送回 app。
stdin 腳本最前面加一行 `$env:USERPROFILE='<暫存家目錄>'`(同 windows-host-files-repro.py)。

情境:
  1. 52 KB 與 10 KB:安裝成功(52 KB 要分批)，還原後整個家目錄與安裝前逐 byte 相同
  2. 52 KB 分批時讀取後設定檔被改過:changedSinceRead,沒覆蓋使用者的修改、沒有留下安裝紀錄
  3. 200 KB:「設定檔太大」(contentTooLarge),主機沒被改動
  4. 1.2 MB(超過讀取上限):安裝被拒絕，主機沒被改動

用法:
  PURRDR_WINDOWS_HOST=user@127.0.0.1 PURRDR_WINDOWS_KEY=<私鑰> python -I scripts/windows-large-settings-repro.py \
    [--package <暫時 swift package 資料夾>] [--filter <swift test 過濾>]
全部綠 exit 0。
"""
import argparse
import base64
import hashlib
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
_spec = importlib.util.spec_from_file_location("upload_repro", os.path.join(HERE, "windows-upload-repro.py"))
repro = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(repro)

PACKAGE_SWIFT = """// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Scratch",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.80.0"),
        .package(url: "https://github.com/apple/swift-nio-ssh.git", from: "0.14.1"),
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
    ],
    targets: [
        .target(name: "PurrdrCore", dependencies: [.product(name: "NIOSSH", package: "swift-nio-ssh"), .product(name: "Crypto", package: "swift-crypto")], path: "src/PurrdrCore"),
        .target(name: "PurrdrSSH", dependencies: ["PurrdrCore", .product(name: "NIOCore", package: "swift-nio"), .product(name: "NIOPosix", package: "swift-nio"), .product(name: "NIOSSH", package: "swift-nio-ssh"), .product(name: "Crypto", package: "swift-crypto")], path: "src/PurrdrSSH"),
        .testTarget(name: "T", dependencies: ["PurrdrCore", "PurrdrSSH"], path: "tests/T"),
    ]
)
"""


def wsl_path(path):
    drive, rest = os.path.splitdrive(os.path.abspath(path))
    return "/mnt/" + drive[0].lower() + rest.replace("\\", "/")


def make_settings(size):
    """合法 JSON、含中文與引號，至少 `size` bytes;有原本的 statusLine。"""
    allow = []
    settings = {"statusLine": {"type": "command", "command": "echo 原本的狀態列"}, "model": "opus",
                "permissions": {"allow": allow}}
    index = 0
    while len(json.dumps(settings, ensure_ascii=False, indent=2).encode()) < size:
        allow.append(f"Bash(git commit -m \"第 {index} 號 設定\":*)")
        index += 1
    return (json.dumps(settings, ensure_ascii=False, indent=2) + "\n").encode()


def snapshot(home):
    """資料夾底下所有項目:相對路徑(用 /)、種類、大小、SHA-256。"""
    entries = {}
    for folder, directories, files in os.walk(home):
        for name in directories:
            entries[os.path.relpath(os.path.join(folder, name), home).replace("\\", "/")] = "dir"
        for name in files:
            full = os.path.join(folder, name)
            with open(full, "rb") as handle:
                data = handle.read()
            entries[os.path.relpath(full, home).replace("\\", "/")] = f"file {len(data)} {hashlib.sha256(data).hexdigest()}"
    return entries


def diff(before, after):
    lines = [f"  新增 {k}" for k in sorted(after.keys() - before.keys())]
    lines += [f"  消失 {k}" for k in sorted(before.keys() - after.keys())]
    lines += [f"  改變 {k}: {before[k]} → {after[k]}" for k in sorted(before.keys() & after.keys()) if before[k] != after[k]]
    return "\n".join(lines)


class Host:
    """檔案橋另一端:真的 PowerShell 與主機狀態檢查。"""

    def __init__(self):
        self.home = tempfile.mkdtemp(prefix="purrdr-largesettings-")
        self.before = {}
        self.original = b""
        self.edited = None
        self.execs = []

    def settings_file(self):
        return os.path.join(self.home, ".claude", "settings.json")

    def exec(self, command, stdin):
        stdin = ("$env:USERPROFILE=" + repro.quote(self.home) + "\n").encode() + stdin
        self.execs.append((len(command), len(stdin), b"$made=@()" in stdin))
        argv = command.split() if repro.LOCAL else repro.ssh_argv(command)
        completed = subprocess.run(argv, input=stdin, capture_output=True, timeout=180)
        return {"stdout": base64.b64encode(completed.stdout).decode(), "stderr": base64.b64encode(completed.stderr).decode(),
                "exit": completed.returncode}

    def reset(self, size):
        shutil.rmtree(self.home, ignore_errors=True)
        os.makedirs(os.path.join(self.home, ".claude"))
        self.original = make_settings(size)
        with open(self.settings_file(), "wb") as handle:
            handle.write(self.original)
        self.before = snapshot(self.home)
        self.edited = None
        self.execs = []
        return True, f"settings.json {len(self.original)} bytes"

    def applies(self):
        return [e for e in self.execs if e[2]]

    def check_installed(self):
        after = snapshot(self.home)
        with open(self.settings_file(), "rb") as handle:
            data = handle.read()
        parsed = json.loads(data.decode())
        original = json.loads(self.original.decode())
        wrapper = parsed.get("statusLine", {}).get("command", "")
        problems = []
        if not (wrapper.startswith("powershell.exe ") and wrapper.endswith("/statusline.ps1'")):
            problems.append(f"statusLine 不是包裝:{wrapper}")
        original.pop("statusLine")
        parsed.pop("statusLine", None)
        if parsed != original:
            problems.append("其他設定被改到")
        for needed in (".purrdr/claude-usage/statusline.ps1", ".purrdr/claude-usage/journal.json"):
            if needed not in after:
                problems.append(f"缺 {needed}")
        leftovers = [k for k in after if ".purrdr-tmp." in k]
        if leftovers:
            problems.append(f"留下暫存檔 {leftovers}")
        batches = len(self.applies())
        return not problems, f"{len(data)} bytes,apply 指令 {batches} 次(stdin {[e[1] for e in self.applies()]} bytes)" + ("" if not problems else ";" + ";".join(problems))

    def check_restored(self):
        after = snapshot(self.home)
        same = after == self.before
        with open(self.settings_file(), "rb") as handle:
            same = same and handle.read() == self.original
        return same, "與安裝前逐 byte 相同(檔案、大小、SHA-256、資料夾)" if same else "不同:\n" + diff(self.before, after)

    def edit(self):
        with open(self.settings_file(), "ab") as handle:
            handle.write(b"\n")
        with open(self.settings_file(), "rb") as handle:
            self.edited = handle.read()
        return True, "已在讀取後改檔"

    def check_cas(self):
        after = snapshot(self.home)
        with open(self.settings_file(), "rb") as handle:
            kept = handle.read() == self.edited
        problems = []
        if not kept:
            problems.append("使用者的修改被覆蓋")
        left = [k for k in after if k.startswith(".purrdr")]
        if left:
            problems.append(f"留下 {left}")
        return not problems, f"apply {len(self.applies())} 次" + ("" if not problems else ";" + ";".join(problems))


def prepare_package(package):
    os.makedirs(os.path.join(package, "src"), exist_ok=True)
    os.makedirs(os.path.join(package, "tests", "T"), exist_ok=True)
    for name in ("PurrdrCore", "PurrdrSSH"):
        target = os.path.join(package, "src", name)
        shutil.rmtree(target, ignore_errors=True)
        shutil.copytree(os.path.join(REPO, "src", name), target)
    with open(os.path.join(package, "Package.swift"), "w", encoding="utf-8") as handle:
        handle.write(PACKAGE_SWIFT)
    shutil.copyfile(os.path.join(HERE, "windows-large-settings-driver.swift"), os.path.join(package, "tests", "T", "Driver.swift"))


def serve(process, bridge, host, results):
    handled = set()
    while True:
        names = sorted(n for n in os.listdir(bridge) if n.startswith("req-") and n.endswith(".json") and n not in handled)
        for name in names:
            handled.add(name)
            with open(os.path.join(bridge, name), encoding="utf-8") as handle:
                request = json.load(handle)
            if request["kind"] == "exec":
                response = host.exec(request["command"], base64.b64decode(request["stdin"]))
            else:
                op = request["op"]
                if op == "reset":
                    ok, detail = host.reset(request["size"])
                    results.append((f"準備 {request['size']} bytes", ok, detail))
                elif op == "edit":
                    ok, detail = host.edit()
                elif op == "check-installed":
                    ok, detail = host.check_installed()
                    results.append(("安裝後", ok, detail))
                elif op == "check-restored":
                    ok, detail = host.check_restored()
                    results.append(("還原／拒絕後與安裝前相同", ok, detail))
                elif op == "check-cas":
                    ok, detail = host.check_cas()
                    results.append(("compare-and-swap 被拒絕後", ok, detail))
                else:
                    ok, detail = False, "未知 op " + op
                response = {"ok": ok, "detail": detail}
            out = os.path.join(bridge, name.replace("req-", "resp-"))
            with open(out + ".tmp", "w", encoding="utf-8") as handle:
                json.dump(response, handle)
            os.replace(out + ".tmp", out)
        if process.poll() is not None and not names:
            return
        time.sleep(0.1)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--package", default=os.path.join(tempfile.gettempdir(), "purrdr-large-settings-pkg"))
    parser.add_argument("--filter", default="")
    args = parser.parse_args()
    prepare_package(args.package)
    bridge = tempfile.mkdtemp(prefix="purrdr-bridge-")
    host = Host()
    results = []
    command = ["wsl", "docker", "run", "--rm", "-v", f"{wsl_path(args.package)}:/src", "-v", f"{wsl_path(bridge)}:/bridge",
               "-w", "/src", "swift:6.4.2-noble", "swift", "test"] + (["--filter", args.filter] if args.filter else [])
    log_path = os.path.join(args.package, "swift-test.log")
    try:
        with open(log_path, "wb") as log:
            process = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT)
            serve(process, bridge, host, results)
        print(f"swift test exit {process.returncode}(完整輸出 {log_path})")
        for label, ok, detail in results:
            print(f"{'綠' if ok else '紅'} {label}:{detail}")
        passed = process.returncode == 0 and all(ok for _, ok, _ in results)
        print("全部綠" if passed else "有紅燈")
        return 0 if passed else 1
    finally:
        shutil.rmtree(host.home, ignore_errors=True)
        shutil.rmtree(bridge, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
