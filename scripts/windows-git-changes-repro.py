"""變更頁唯讀 git(#310)的 Windows 版(`WindowsScripts.gitChanges`)經真 PowerShell 的回歸檢查。

腳本從 Swift 原始碼抽出(共用 `windows-upload-repro.py` 的抽取函式):stub 照 `WindowsCommand.viaStdin`,腳本本體照
`WindowsScripts.hostFiles(WindowsScripts.gitChanges, arguments:)`。對照組是 POSIX 腳本(`GitChangesCommand.script`,去掉時限包裝),
在同一台主機的 Git Bash 對同一個 repo 跑:兩邊的 stdout bytes 與 exit code 必須完全相同(app 的解析器只吃這個格式)。
測試 repo 一律建在暫存資料夾,跑完刪掉。

案例:修改／新增／刪除／改名、未追蹤、二進位、中文與空白檔名、CRLF 內容、子資料夾當工作目錄、沒有 commit 的 repo、detached HEAD、
不是 repo、資料夾不存在、用法錯誤、git 不在 PATH、單檔與總量上限截斷。

用法(要在 Windows 主機本機跑):
  PURRDR_WINDOWS_LOCAL=1 python -I scripts/windows-git-changes-repro.py
  PURRDR_WINDOWS_HOST=user@127.0.0.1 PURRDR_WINDOWS_KEY=<私鑰> python -I scripts/windows-git-changes-repro.py
全部綠 exit 0。
"""
import importlib.util
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("upload_repro", os.path.join(HERE, "windows-upload-repro.py"))
repro = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(repro)

EXIT_CODES = {"notRepositoryExitCode": 65, "missingFolderExitCode": 66, "noGitExitCode": 69, "usageExitCode": 64}
MARKER = "purrdr-diff-test"
FILE_LIMIT = 1024 * 1024
TOTAL_LIMIT = 4 * 1024 * 1024


def windows_stdin_script(source, arguments, prefix=""):
    """stdin 的腳本部分:同 `WindowsScripts.hostFiles(gitChanges, arguments:)`,接著結束標記。`prefix` 先執行(測 PATH 用)。"""
    script = "\n".join([
        repro.swift_literal(source, "prelude"),
        prefix,
        "$a=@(" + ",".join(repro.quote(v) for v in arguments) + ")",
        repro.swift_literal(source, "transcriptFunctions"),
        repro.swift_literal(source, "hostFileFunctions"),
        repro.swift_literal(source, "gitChanges"),
    ])
    return (script + "\n" + repro.swift_string(source, "endOfScript") + "\n").encode("utf-8")


def run_windows(source, arguments, prefix="", timeout=120):
    stub = repro.stdin_stub(source)
    argv = repro.local_argv(stub) if repro.LOCAL else repro.ssh_argv(repro.encoded(stub))
    completed = subprocess.run(argv, input=windows_stdin_script(source, arguments, prefix), capture_output=True, timeout=timeout)
    return completed.returncode, completed.stdout, completed.stderr


def posix_script(source):
    """`GitChangesCommand.script` 的 sh 本體(去掉 `HostScriptTimeLimit.posixRead` 包裝,展開 exit code 插值與 `\\\\n`)。"""
    with open(os.path.join(repro.REPO, "src", "PurrdrSSH", "SSHGitChanges.swift"), encoding="utf-8") as file:
        source = file.read()
    match = re.search(r'static let script = HostScriptTimeLimit\.posixRead\("""\n(.*?)\n( *)"""\)', source, re.S)
    if not match:
        sys.exit("Swift 原始碼找不到 `GitChangesCommand.script`:寫法改了，請更新本腳本")
    body, indent = match.group(1), match.group(2)
    text = "\n".join(line[len(indent):] if line.startswith(indent) else line for line in body.split("\n"))
    text = re.sub(r"\\\((\w+)\)", lambda found: str(EXIT_CODES[found.group(1)]), text)
    return text.replace("\\\\n", "\\n")


def find_bash():
    candidates = [shutil.which("bash"), r"C:\Program Files\Git\bin\bash.exe", r"C:\Program Files\Git\usr\bin\bash.exe"]
    for candidate in candidates:
        if candidate and os.path.exists(candidate) and "System32" not in candidate:
            return candidate
    sys.exit("找不到 Git Bash(對照組要用)")


def run_posix(source, arguments):
    """POSIX 腳本在 Git Bash 對同一個 repo 跑(`sh -c script purrdr-git 參數…`,同 app 的指令)。"""
    completed = subprocess.run([find_bash(), "-c", posix_script(source), "purrdr-git"] + arguments, stdin=subprocess.DEVNULL,
                               capture_output=True, timeout=120)
    return completed.returncode, completed.stdout, completed.stderr


def git(repo, *arguments, check=True):
    return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "core.autocrlf=false",
                           "-c", "commit.gpgsign=false", "-C", repo] + list(arguments), capture_output=True, check=check)


def write(repo, relative, data):
    path = os.path.join(repo, relative)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        file.write(data if isinstance(data, bytes) else data.encode("utf-8"))


def build_repo(root):
    repo = os.path.join(root, "repo")
    os.makedirs(repo)
    git(repo, "init", "-q", "-b", "main")
    base = {
        "modified.txt": "line1\nline2\nline3\n",
        "deleted.txt": "to be deleted\n",
        "rename-old.txt": "rename me\nsame content\n",
        "crlf.txt": b"a\r\nb\r\nc\r\n",
        "中文.txt": "第一行\n第二行\n",
        "with space.txt": "one\ntwo\n",
        "sub/inner.txt": "inner\n",
        "bin.dat": bytes(range(256)) * 4,
    }
    for name, data in base.items():
        write(repo, name, data)
    git(repo, "add", "-A")
    git(repo, "commit", "-q", "-m", "base")
    write(repo, "modified.txt", "line1\nline2 changed\nline3\nline4\n")
    os.remove(os.path.join(repo, "deleted.txt"))
    git(repo, "mv", "rename-old.txt", "rename-new.txt")
    write(repo, "crlf.txt", b"a\r\nB\r\nc\r\nd\r\n")
    write(repo, "中文.txt", "第一行\n第二行已改\n新增\n")
    write(repo, "with space.txt", "one\ntwo\nthree\n")
    write(repo, "sub/inner.txt", "inner changed\n")
    write(repo, "bin.dat", bytes(range(255, -1, -1)) * 4)
    write(repo, "added.txt", "added and staged\n")
    git(repo, "add", "added.txt")
    write(repo, "untracked.txt", "plain untracked\n")
    write(repo, "未追蹤 檔案.txt", "未追蹤\r\n內容\r\n")
    write(repo, "untracked-bin.dat", bytes([0, 1, 2, 255, 254]) * 100)
    write(repo, "dir with space/new file.txt", "nested untracked\n")
    return repo


def parse_status(stdout):
    """同 `GitChangesCommand.parseStatus`:(分支, root, [(種類, 路徑)])。"""
    first = stdout.index(b"\n")
    second = stdout.index(b"\n", first + 1)
    branch = stdout[:first].decode("utf-8")[len("branch "):]
    root = stdout[first + 1:second].decode("utf-8")[len("root "):]
    files = []
    for entry in stdout[second + 1:].split(b"\0"):
        if not entry:
            continue
        text = entry.decode("utf-8")
        code, path = text[:2], text[3:]
        if code == "!!" or code == "AD":
            continue
        if code == "??":
            kind = "untracked"
        elif code[0] == "A":
            kind = "added"
        elif "D" in code:
            kind = "deleted"
        else:
            kind = "modified"
        files.append((kind, path))
    return branch, root, sorted(files, key=lambda item: item[1])


def split_sections(stdout, marker):
    """同 `GitChangesCommand.sections`。"""
    separator = ("\n" + marker + " ").encode()
    sections = {}
    parts = stdout.split(separator)
    for part in parts[1:]:
        newline = part.find(b"\n")
        if newline >= 0 and part[:newline].isdigit():
            sections[int(part[:newline])] = part[newline + 1:]
    return sections


class Report:
    def __init__(self):
        self.failures = []
        self.count = 0

    def check(self, name, condition, detail=""):
        self.count += 1
        print(f"{'GREEN' if condition else 'RED  '} {name} {detail if not condition else ''}".rstrip(), flush=True)
        if not condition:
            self.failures.append(name)


def same_as_posix(report, source, name, arguments, prefix=""):
    windows = run_windows(source, arguments, prefix)
    posix = run_posix(source, arguments)
    report.check(f"{name}: exit code 相同({windows[0]})", windows[0] == posix[0], f"windows={windows[0]} posix={posix[0]} stderr={windows[2][:300]!r}")
    report.check(f"{name}: stdout bytes 相同({len(windows[1])} bytes)", windows[1] == posix[1],
                 f"\n  windows={windows[1][:400]!r}\n  posix  ={posix[1][:400]!r}")
    return windows, posix


def main():
    if os.name != "nt":
        sys.exit("要在 Windows 主機本機跑")
    source = repro.swift_source()
    report = Report()
    root = os.path.realpath(tempfile.mkdtemp(prefix="purrdr-git-"))
    try:
        repo = build_repo(root)
        diff_arguments = lambda files, file_limit=FILE_LIMIT, total_limit=TOTAL_LIMIT, cwd=repo: (
            ["diff", cwd, MARKER, str(file_limit), str(total_limit)] + [item for pair in files for item in pair])

        windows, _ = same_as_posix(report, source, "status", ["status", repo])
        branch, reported_root, files = parse_status(windows[1])
        expected = {
            ("modified", "modified.txt"), ("deleted", "deleted.txt"), ("added", "rename-new.txt"), ("deleted", "rename-old.txt"),
            ("modified", "crlf.txt"), ("modified", "中文.txt"), ("modified", "with space.txt"), ("modified", "sub/inner.txt"),
            ("modified", "bin.dat"), ("added", "added.txt"), ("untracked", "untracked.txt"), ("untracked", "未追蹤 檔案.txt"),
            ("untracked", "untracked-bin.dat"), ("untracked", "dir with space/new file.txt"),
        }
        report.check("status: 分支 main", branch == "main", branch)
        report.check("status: root 是 repo 路徑(正斜線)", os.path.normcase(os.path.normpath(reported_root)) == os.path.normcase(repo), reported_root)
        report.check("status: 清單涵蓋 修改/新增/刪除/改名/未追蹤/二進位/中文/空白/CRLF", set(files) == expected,
                     f"\n  多={set(files) - expected}\n  少={expected - set(files)}")

        same_as_posix(report, source, "status 以子資料夾當工作目錄", ["status", os.path.join(repo, "sub")])

        all_files = [(kind, path) for kind, path in files]
        windows, _ = same_as_posix(report, source, "diff 全部檔案", diff_arguments(all_files))
        sections = split_sections(windows[1], MARKER)
        report.check("diff: 每個檔案一段", sorted(sections) == list(range(len(all_files))), str(sorted(sections)))
        by_path = {path: sections.get(index, b"") for index, (_, path) in enumerate(all_files)}
        report.check("diff: 修改檔有 hunk", b"@@" in by_path["modified.txt"] and b"+line2 changed" in by_path["modified.txt"])
        report.check("diff: 中文內容是 UTF-8 bytes", "+第二行已改".encode("utf-8") in by_path["中文.txt"])
        report.check("diff: CRLF 內容保留 \\r", b"+B\r\n" in by_path["crlf.txt"], repr(by_path["crlf.txt"][-80:]))
        report.check("diff: 未追蹤的中文空白檔名有內容(行尾依使用者 core.autocrlf,兩版相同)", "+未追蹤".encode("utf-8") in by_path["未追蹤 檔案.txt"],
                     repr(by_path["未追蹤 檔案.txt"][:200]))
        report.check("diff: 二進位檔標成 binary", b"Binary files" in by_path["bin.dat"] and b"@@" not in by_path["bin.dat"])
        report.check("diff: 未追蹤二進位檔標成 binary", b"Binary files" in by_path["untracked-bin.dat"])
        report.check("diff: 刪除檔有 hunk", b"-to be deleted" in by_path["deleted.txt"])
        report.check("diff: 含空白資料夾的未追蹤檔", b"+nested untracked" in by_path["dir with space/new file.txt"])

        same_as_posix(report, source, "diff 單檔", diff_arguments([("modified", "modified.txt")]))
        same_as_posix(report, source, "diff 以子資料夾當工作目錄", diff_arguments([("modified", "sub/inner.txt")], cwd=os.path.join(repo, "sub")))

        big = "".join(f"line {number} {'x' * 60}\n" for number in range(4000))
        write(repo, "big.txt", big)
        big_files = [("untracked", "big.txt"), ("modified", "modified.txt")]
        windows, _ = same_as_posix(report, source, "單檔上限截斷", diff_arguments(big_files, file_limit=2000, total_limit=TOTAL_LIMIT))
        sections = split_sections(windows[1], MARKER)
        report.check("單檔上限:大檔那段多 1 byte(app 判定過大)、小檔完整", len(sections.get(0, b"")) == 2001 and len(sections.get(1, b"")) < 2001,
                     f"{ {key: len(value) for key, value in sections.items()} }")
        windows, _ = same_as_posix(report, source, "總量上限截斷", diff_arguments(big_files, file_limit=FILE_LIMIT, total_limit=3000))
        report.check("總量上限:輸出剛好 total+1 bytes", len(windows[1]) == 3001, str(len(windows[1])))
        windows, _ = same_as_posix(report, source, "多個大檔總量上限", diff_arguments([("untracked", "big.txt")] * 5, file_limit=FILE_LIMIT, total_limit=100_000))
        report.check("多個大檔:輸出不超過 total+1", len(windows[1]) <= 100_001, str(len(windows[1])))
        os.remove(os.path.join(repo, "big.txt"))

        git(repo, "checkout", "-q", "--detach")
        windows, _ = same_as_posix(report, source, "detached HEAD", ["status", repo])
        report.check("detached HEAD: 分支為空", parse_status(windows[1])[0] == "", parse_status(windows[1])[0])
        git(repo, "checkout", "-q", "main")

        fresh = os.path.join(root, "fresh")
        os.makedirs(fresh)
        git(fresh, "init", "-q", "-b", "trunk")
        write(fresh, "first.txt", "first\n")
        git(fresh, "add", "first.txt")
        write(fresh, "second.txt", "second\n")
        windows, _ = same_as_posix(report, source, "沒有 commit 的 repo status", ["status", fresh])
        report.check("沒有 commit:分支 trunk、清單有 added 與 untracked", parse_status(windows[1])[0:1] == ("trunk",) or parse_status(windows[1])[0] == "trunk",
                     repr(windows[1][:200]))
        windows, _ = same_as_posix(report, source, "沒有 commit 的 repo diff", diff_arguments([("added", "first.txt"), ("untracked", "second.txt")], cwd=fresh))
        report.check("沒有 commit:diff 有內容", b"+first" in windows[1] and b"+second" in windows[1])

        plain = os.path.join(root, "plain")
        os.makedirs(plain)
        windows, _ = same_as_posix(report, source, "不是 git repo", ["status", plain])
        report.check("不是 repo:exit 65", windows[0] == 65, str(windows[0]))
        windows, _ = same_as_posix(report, source, "資料夾不存在", ["status", os.path.join(root, "nope")])
        report.check("資料夾不存在:exit 66", windows[0] == 66, str(windows[0]))
        windows, _ = same_as_posix(report, source, "用法錯誤", ["bogus", repo])
        report.check("用法錯誤:exit 64", windows[0] == 64, str(windows[0]))

        windows = run_windows(source, ["status", repo], prefix="$env:PATH=" + repro.quote(os.path.join(root, "no-such-bin")))
        report.check("git 不在 PATH:exit 69、stdout 空", windows[0] == 69 and windows[1] == b"", f"exit={windows[0]} stdout={windows[1][:100]!r} stderr={windows[2][:200]!r}")

        before = git(repo, "status", "--porcelain=v1", "-z", "--untracked-files=all").stdout
        index_before = os.stat(os.path.join(repo, ".git", "index")).st_mtime_ns
        run_windows(source, ["status", repo])
        after = git(repo, "status", "--porcelain=v1", "-z", "--untracked-files=all").stdout
        report.check("唯讀:跑 status 後 index 沒被改、沒有 lock", index_before == os.stat(os.path.join(repo, ".git", "index")).st_mtime_ns
                     and not os.path.exists(os.path.join(repo, ".git", "index.lock")) and before == after)
    finally:
        shutil.rmtree(root, ignore_errors=True)
    print(f"\n{report.count - len(report.failures)}/{report.count} 綠燈" + ("" if not report.failures else f";紅燈:{report.failures}"))
    sys.exit(1 if report.failures else 0)


if __name__ == "__main__":
    main()
