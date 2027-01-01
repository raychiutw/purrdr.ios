#!/usr/bin/env bash
# scripts/verify.sh 的測試(#1679):決定規則的表格案例與 mutation、基準的推算、執行與失敗回報、中斷。
# 不跑任何真的建置或測試:檢查指令以 VERIFY_RUNNER 或 PATH 上的假指令取代,git 用暫存 repo。
# 需要 bash 的 job control(中斷測試);被 sh 呼叫時換成 bash。
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
set -eu
cd "$(dirname "$0")/../.."
. scripts/tests/mutation-helper.sh
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0
bad() { echo "FAIL: $1"; fail=1; }
tool=scripts/verify.sh
unset VERIFY_RUNNER VERIFY_LOCK VERIFY_LOG_DIR VERIFY_KILL_GRACE

# ── 1. 決定規則:檔案|期望的檢查(依固定順序)──
S=swift-test; G=workflow-guards; T=script-tests; P=package-ios; A=app-build; I=ios-tests; D=ui-daily
all="$S $T $G $P $I $D"   # 全跑;app 編譯由日常組代替
cat > "$work/table" <<EOF
GLOSSARY.md|
README.md|
AGENTS.md|$S
DESIGN.md|$S
NOTICE|$S
docs/adr/0001-x.md|$S
docs/site/purrdr/index.html|$S
CHANGELOG.md|$S $G
src/PurrdrCore/HostSyncJournal.swift|$S $P $A $I
src/PurrdrCore/ChatPositioning.swift|$S $P $A $I
src/PurrdrHTTPS/RelayTransport.swift|$S $P $A $I
src/PurrdrSSH/SSHHostChannel.swift|$S $P $A $I
src/PurrdrAgentFeatures/SendWhenDoneModel.swift|$S $P $A $I
src/PurrdrNotificationContent/LiveActivity.swift|$S $P $A $I
src/PurrdrFeatures/HostServiceAccess.swift|$S $P $I $D
src/PurrdrFeatures/LaunchFlag.swift|$S $P $I $D
src/PurrdrDesign/Colors.swift|$S $P $I $D
src/App/Purrdr/PurrdrApp.swift|$S $P $D
src/App/Purrdr/Localizable.xcstrings|$S $P $D
src/App/PurrdrWidgets/PurrdrWidgets.swift|$S $P $D
src/App/Purrdr.xcodeproj/project.pbxproj|$S $T $G $P $D
src/PurrdrDemo/DemoHost.swift|$S $P $D
tests/PurrdrUITests/ConversationUITests.swift|$S $D
tests/PurrdrUITests/LaunchFlag.swift|$S $P $D
tests/PurrdrIOSTests/Tests/ChatSelfSizingTests.swift|$S $I
tests/PurrdrIOSTests/Package.swift|$S $T $I
tests/PurrdrTestSupport/FakeHost.swift|$S $P $I
tests/PurrdrTestSupport/LaunchWatchdog.swift|$S $P $I $D
tests/PurrdrCoreTests/MarkdownTests.swift|$S
Package.swift|$S $T $P $I $D
vendor/purrdr-host/VERSION|$S $P
scripts/record-herdr-fixture.sh|$S $T
scripts/ui-test.sh|$S $T
scripts/strings.py|$S $T $P
scripts/check-beta-workflow.sh|$S $T $G
scripts/workflow-tolerated/common.tsv|$S $T $G
.github/workflows/ci.yml|$S $T $G
prototype/x.html|$all
something-new.yaml|$all
src/NewTarget/A.swift|$all
EOF

# 印出不符的案例;全部相符時沒有輸出。
table_mismatches() {
  while IFS='|' read -r file expected; do
    got="$(printf '%s\n' "$file" | bash "$1" --plan | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
    [ "$got" = "$expected" ] || echo "${file}:期望「${expected}」得到「${got}」"
  done < "$work/table"
}
out="$(table_mismatches "$tool")"
[ -z "$out" ] || bad "規則表不符:
$out"

plan() { bash "$tool" --plan "$@" | cut -f1 | tr '\n' ' ' | sed 's/ $//'; }
[ "$(printf 'src/PurrdrFeatures/A.swift\n' | plan --ci)" = "$S $P $A $I $D" ] || bad "--ci 要列出 app 編譯(CI 不跑日常組,不能由它代替)"
[ "$(printf 'tests/PurrdrUITests/A.swift\n' | plan --ci)" = "$S $D" ] || bad "--ci 只改 UI 測試不必編 app"
[ "$(: | plan)" = "" ] || bad "沒有改動不該有檢查"
[ "$(printf 'src/PurrdrCore/A.swift\n' | plan --daily)" = "$S $P $I $D" ] || bad "核心加 --daily(app 編譯由日常組代替)"
[ "$(: | plan --daily)" = "$D" ] || bad "--daily 要能手動加日常組"
[ "$(printf 'src/PurrdrCore/A.swift\n' | plan --full)" = "$S $P $I $D ui-full" ] || bad "--full 要含日常組與完整組"
[ "$(printf 'docs/a.md\nsrc/PurrdrCore/A.swift\n' | plan)" = "$S $P $A $I" ] || bad "多個檔案要取聯集"
printf 'src/PurrdrCore/A.swift\nsrc/PurrdrCore/B.swift' | bash "$tool" --plan | grep -q "A.swift 等 2 個檔案" || bad "原因要列出檔案與數量(最後一行沒換行也算)"

# 依賴閉包由 Package.swift(與 iOS 測試套件、app 專案)推得:規則漏掉任何一個 target 就紅。
deps_of() { # target 名稱 → 「路徑」與它直接依賴的 Purrdr* 名稱
  awk -v want="$1" '
    /^[[:space:]]*targets: \[/ { in_targets = 1 }
    !in_targets { next }
    /\.(target|testTarget)\(/ { open = 1; name = ""; body = ""; next }
    open && name == "" && /name: "/ { split($0, q, "\""); name = q[2]; next }
    open && /path: "/ {
      split($0, q, "\"")
      if (name == want) { print "path " q[2]; n = split(body, w, "\""); for (i = 2; i <= n; i += 2) if (w[i] ~ /^Purrdr/) print "dep " w[i] }
      open = 0; next
    }
    open { sub(/\/\/.*/, ""); body = body $0 }
  ' Package.swift
}
closure() { # 起點們 → 閉包裡所有 target 名稱
  seen=" "; queue="$*"
  while [ -n "$queue" ]; do
    set -- $queue; t="$1"; shift; queue="$*"
    case "$seen" in *" $t "*) continue ;; esac
    seen="$seen$t "
    queue="$queue $(deps_of "$t" | awk '$1 == "dep" { print $2 }' | tr '\n' ' ')"
    queue="$(echo $queue)"
  done
  echo $seen
}
ios_closure="$(closure $(sed -n 's/.*\.product(name: "\(Purrdr[A-Za-z]*\)", package: "Purrdr").*/\1/p' tests/PurrdrIOSTests/Package.swift))"
app_closure="$(closure $(sed -n 's/^[[:space:]]*productName = \(Purrdr[A-Za-z]*\);$/\1/p' src/App/Purrdr.xcodeproj/project.pbxproj | grep -vx -e Purrdr -e PurrdrUITests -e PurrdrNotificationService -e PurrdrWidgets | sort -u))"
case " $ios_closure " in *" PurrdrHTTPS "*) ;; *) bad "iOS 測試的依賴閉包沒推出來:$ios_closure" ;; esac
case " $app_closure " in *" PurrdrHTTPS "*) ;; *) bad "app 的依賴閉包沒推出來:$app_closure" ;; esac
for t in $ios_closure; do
  path="$(deps_of "$t" | awk '$1 == "path" { print $2 }')"
  case " $(printf '%s/A.swift\n' "$path" | plan) " in *" $I "*) ;; *) bad "iOS 測試依賴 $t,改它卻不跑 iOS 專用測試" ;; esac
done
for t in $app_closure; do
  path="$(deps_of "$t" | awk '$1 == "path" { print $2 }')"
  case " $(printf '%s/A.swift\n' "$path" | plan) " in *" $A "*|*" $D "*) ;; *) bad "app 依賴 $t,改它卻不編 app" ;; esac
done

# ── 2. 規則的 mutation:每個改壞的版本都要讓表格抓到 ──
mroot="$work/mroot"
mkdir -p "$mroot/scripts" "$mroot/tests/PurrdrUITests" "$mroot/tests/PurrdrTestSupport" "$mroot/src/PurrdrFeatures"
cp -P tests/PurrdrUITests/LaunchFlag.swift tests/PurrdrUITests/LaunchWatchdog.swift "$mroot/tests/PurrdrUITests/"
cp "$tool" "$mroot/scripts/mut.sh"
[ -z "$(table_mismatches "$mroot/scripts/mut.sh")" ] || bad "假根目錄跑原版就不符,mutation 結果不可信"
mut() {
  sed_mutation "$1" "$2" "$tool" "$mroot/scripts/mut.sh" || return 0
  [ -n "$(table_mismatches "$mroot/scripts/mut.sh")" ] || bad "mutation 沒被擋下:$1"
}
mut "Features 不跑日常組" 's/\(add "改到畫面與 UIKit 行為" .*\) ui-daily ;;/\1 ;;/'
mut "核心不跑 iOS 測試" 's/add "核心" swift-test package-ios app-build ios-tests/add "核心" swift-test package-ios app-build/'
mut "核心不編 app" 's/add "核心" swift-test package-ios app-build/add "核心" swift-test package-ios/'
mut "日常組沒代替 app 編譯" 's/\[ "\$check" = app-build \] && \[ -n "\$daily_reason" \]/false/'
mut "文件不跑 swift test" 's/add "守門測試會讀的文件" swift-test/add "守門測試會讀的文件"/'
mut "不認得的檔案不全跑" 's/add "不認得的檔案,全跑" .*/add "x" swift-test ;;/'
mut "CI 不跑工作流程守門" 's/add "CI 與工作流程" script-tests workflow-guards/add "CI 與工作流程" script-tests/'
mut "UI 測試不跑日常組" 's/add "UI 測試" swift-test ui-daily/add "UI 測試" swift-test/'
if sed_mutation "--ci 也用日常組代替 app 編譯" 's/\[ "$ci" = 0 \] && //' "$tool" "$mroot/scripts/mut.sh"; then
  printf 'src/PurrdrFeatures/A.swift\n' | bash "$mroot/scripts/mut.sh" --plan --ci | grep -q "^$A" && bad "mutation 沒被擋下:--ci 也用日常組代替 app 編譯"
fi
mut "啟動旗標規則被拿掉" 's/\*LaunchFlag\*)/*NoSuchFlag*)/'
mut "符號連結規則被拿掉" 's/add "編進 UI 測試的符號連結"/: "x"/'

# ── 3. 基準與改動的檔案(暫存 repo)──
repo="$work/repo"
mkdir -p "$repo/scripts"
cp "$tool" "$repo/scripts/verify.sh"
g() { git -C "$repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
commit() { mkdir -p "$repo/$(dirname "$1")"; echo "$1" >> "$repo/$1"; g add -A; g commit -qm "$1"; }
g init -q
g symbolic-ref HEAD refs/heads/master
commit README.md
g update-ref refs/remotes/origin/master HEAD
g checkout -qb integration/x
commit src/PurrdrFeatures/OnIntegration.swift
g update-ref refs/remotes/origin/integration/x HEAD
g checkout -qb feature/y
commit src/PurrdrCore/Mine.swift
list() { bash "$repo/scripts/verify.sh" --list "$@" 2>&1; }

out="$(list)" || bad "--list 失敗:$out"
echo "$out" | grep -q "改動 1 個檔案" || bad "票分支的基準要是整合分支:$out"
echo "$out" | grep -q "UI 日常組" && bad "整合分支上別人的改動被算進來:$out"
out="$(list --base master)"
echo "$out" | grep -q "改動 2 個檔案" && echo "$out" | grep -q "UI 日常組" || bad "--base 沒有作用:$out"

# 未提交、未追蹤、刪除與改名的來源都要算。
echo more >> "$repo/README.md"
mkdir -p "$repo/tests/PurrdrUITests"; echo u > "$repo/tests/PurrdrUITests/新的.swift"
out="$(list --base HEAD)"
echo "$out" | grep -q "UI 日常組:UI 測試:tests/PurrdrUITests/新的.swift" || bad "非 ASCII 路徑的未追蹤檔案沒原樣讀出:$out"
g mv src/PurrdrFeatures/OnIntegration.swift src/PurrdrCore/Moved.swift
out="$(list)"
echo "$out" | grep -q "改動 5 個檔案" || bad "未提交／未追蹤／改名沒算全:$out"
echo "$out" | grep -q "OnIntegration.swift" || bad "改名的來源路徑要算:$out"
g add -A; g commit -qm wip

# 整合分支本身對 master 算。
g checkout -q integration/x
out="$(list)"
echo "$out" | grep -q "改動 1 個檔案" && echo "$out" | grep -q "UI 日常組" || bad "整合分支要對 master 算:$out"

# 票分支已合進某個整合分支:不能把基準算成 HEAD。
g checkout -q -b feature/merged origin/integration/x; commit src/PurrdrCore/Merged.swift
g checkout -q -b integration/has-it origin/integration/x; g merge -q --no-ff feature/merged -m merge
g checkout -q feature/merged
out="$(list)"
echo "$out" | grep -q "沒有需要跑的檢查" && bad "已合進整合分支的票算成沒有改動:$out"
echo "$out" | grep -q "swift test" || bad "已合進整合分支的票要照樣列出檢查:$out"
rc=0; out="$(list --base HEAD)" || rc=$?
[ "$rc" = 0 ] && echo "$out" | grep -q "沒有需要跑的檢查" || bad "明確給 --base 且沒有差異要照常(rc=$rc):$out"
if sed_mutation "基準沒排除已合進的整合分支" '/merge-base --is-ancestor HEAD "$ref" || continue/s/.*/        ;;/' "$tool" "$work/mut-base.sh"; then
  # 改過的腳本本身不能算進改動,否則永遠「有改動」。
  g update-index --assume-unchanged scripts/verify.sh
  cp "$work/mut-base.sh" "$repo/scripts/verify.sh"
  list | grep -q "沒有需要跑的檢查" || bad "mutation 沒被擋下:基準沒排除已合進的整合分支"
  g update-index --no-assume-unchanged scripts/verify.sh
  g checkout -q -- scripts/verify.sh
fi
g branch -q -D integration/has-it
# 沒有 master、唯一的整合分支又包含 HEAD:沒有候選。
lone="$work/lone"; mkdir -p "$lone/scripts"; cp "$tool" "$lone/scripts/verify.sh"
git -C "$lone" init -q; git -C "$lone" symbolic-ref HEAD refs/heads/feature/z
git -C "$lone" add -A; git -C "$lone" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm a
git -C "$lone" update-ref refs/remotes/origin/integration/only HEAD
rc=0; out="$(bash "$lone/scripts/verify.sh" --list 2>&1)" || rc=$?
[ "$rc" = 2 ] && echo "$out" | grep -q -- "--base" || bad "沒有候選基準要以 2 要求 --base(rc=$rc):$out"

# 改了核心卻沒選日常組要提示;選了就不提示。
g checkout -q feature/merged
out="$(list)"; echo "$out" | grep -q "就加 --daily" || bad "只改核心沒有提示 --daily:$out"
out="$(list --daily)"; echo "$out" | grep -q "就加 --daily" && bad "已加 --daily 不必提示:$out"
g checkout -q master

# 本機 master 上還沒推的 commit 也要算。
g checkout -q master; commit docs/local.md
out="$(list)"
echo "$out" | grep -q "改動 1 個檔案" || bad "本機 master 的 commit 沒算到:$out"
g reset -q --hard origin/master

# 兩個不相干的分岔點:不猜,要求 --base。
g checkout -qb integration/a master; commit docs/a.md
g checkout -qb integration/b master; commit docs/b.md
g checkout -qb feature/both integration/a; g merge -q --no-ff integration/b -m merge
rc=0; out="$(list)" || rc=$?
[ "$rc" = 2 ] && echo "$out" | grep -q -- "--base" || bad "算不出基準時要以 2 結束並要求 --base(rc=$rc):$out"
rc=0; out="$(list --base no-such-ref)" || rc=$?
[ "$rc" = 2 ] || bad "無效的 --base 要以 2 結束(rc=$rc)"
rc=0; out="$(list --ci)" || rc=$?
[ "$rc" = 2 ] || bad "--ci 沒搭配 --plan 要以 2 結束(rc=$rc)"
rc=0; out="$(list --nope)" || rc=$?
[ "$rc" = 2 ] || bad "不認得的參數要以 2 結束(rc=$rc)"

# ── 4. 執行與失敗回報(VERIFY_RUNNER 替身)──
g checkout -q feature/y
# 讓除了完整組以外的每種檢查都被選到(完整組由 --full 帶)。
echo p > "$repo/Package.swift"; mkdir -p "$repo/.github"; echo w > "$repo/.github/x.yml"
cat > "$work/runner" <<'F'
#!/bin/sh
echo "start $1" >> "$FAKE_LOG"
echo "output of $1"
echo "end $1" >> "$FAKE_LOG"
[ "$1" != "${FAKE_FAIL:-}" ] || exit 3
F
chmod +x "$work/runner"
run() { # 失敗的檢查名稱
  rm -rf "$work/logs"; : > "$work/calls"
  rc=0
  FAKE_LOG="$work/calls" FAKE_FAIL="$1" VERIFY_RUNNER="$work/runner" VERIFY_LOG_DIR="$work/logs" \
    bash "$repo/scripts/verify.sh" --base integration/x --full > "$work/out" 2>&1 || rc=$?
}
run ""
[ "$rc" = 0 ] || bad "全部通過要以 0 結束(rc=$rc):$(cat "$work/out")"
for c in swift-test script-tests workflow-guards package-ios ios-tests ui-daily ui-full; do
  grep -qx "start $c" "$work/calls" && grep -q "output of $c" "$work/logs/$c.log" || bad "$c 沒執行或沒有紀錄"
done
# 依序:package iOS 在第一批之後;模擬器的項目一個結束才開始下一個。
order="$(grep -E ' (package-ios|ios-tests|ui-daily|ui-full)$' "$work/calls" | tr '\n' ' ')"
[ "$order" = "start package-ios end package-ios start ios-tests end ios-tests start ui-daily end ui-daily start ui-full end ui-full " ] || bad "順序不對:$order"
[ "$(sed -n '/start package-ios/q;/^end /p' "$work/calls" | wc -l | tr -d ' ')" = 3 ] || bad "package iOS 要等第一批做完"

for c in swift-test script-tests workflow-guards package-ios ios-tests ui-daily; do
  run "$c"
  [ "$rc" = 1 ] || bad "$c 失敗時整體要以 1 結束(rc=$rc)"
  grep -q "失敗(結束碼 3).*$work/logs/$c.log" "$work/out" || bad "$c 失敗時摘要沒指出項目與紀錄:$(cat "$work/out")"
  grep -qx "end ui-full" "$work/calls" || bad "$c 失敗後其餘要照跑完"
done

# mutation:失敗不影響結束碼的版本要被抓到。
sed_mutation "失敗不記" 's/^      failed=1$/      :/' "$tool" "$repo/scripts/verify.sh" && {
  run swift-test
  [ "$rc" != 1 ] || bad "mutation 沒被擋下:失敗不記"
}
cp "$tool" "$repo/scripts/verify.sh"

# --list 不執行。
: > "$work/calls"
FAKE_LOG="$work/calls" VERIFY_RUNNER="$work/runner" bash "$repo/scripts/verify.sh" --list > /dev/null 2>&1
[ ! -s "$work/calls" ] || bad "--list 不該執行"

# ── 5. 實際指令(PATH 上的假指令):package iOS 只編 arm64、warning 不是 0 要失敗、模擬器經鎖 ──
bin="$work/bin"; mkdir -p "$bin" "$repo/tests/PurrdrIOSTests"
cat > "$bin/fake" <<'F'
#!/bin/sh
echo "$(basename "$0") $*" >> "$FAKE_LOG"
case "$(basename "$0")" in
  xcodebuild)
    # 像真的一樣留下建置產物,才驗得到清理。
    while [ $# -gt 0 ]; do [ "$1" != -derivedDataPath ] || mkdir -p "$2/Build"; shift; done ;;
  xcrun) printf '{"warningCount":%s,"warnings":[]}' "${FAKE_WARNINGS:-0}" ;;
  lockf) shift; exec "$@" ;;
esac
F
chmod +x "$bin/fake"
for n in swift xcodebuild xcrun lockf; do cp "$bin/fake" "$bin/$n"; done
printf '#!/bin/sh\necho "strings $*" >> "$FAKE_LOG"\n' > "$repo/scripts/strings.sh"
chmod +x "$repo/scripts/strings.sh"
real() {
  g checkout -q -- .; g clean -qfd
  mkdir -p "$repo/$(dirname "$2")"
  : > "$work/calls"; rm -rf "$work/logs"; rc=0
  printf '%s\n' "$1" > "$repo/$2"
  PATH="$bin:$PATH" FAKE_LOG="$work/calls" FAKE_WARNINGS="$3" VERIFY_LOCK="$work/lock" VERIFY_LOG_DIR="$work/logs" \
    bash "$repo/scripts/verify.sh" --base HEAD ${4:-} > "$work/out" 2>&1 || rc=$?
}
echo keep > "$repo/tests/PurrdrIOSTests/.keep"
echo .derivedData/ > "$repo/.gitignore"
g add -A; g commit -qm fakes
mkdir -p "$repo/src/PurrdrDesign"
real "a" src/PurrdrDesign/A.swift 0
# 日常組走 scripts/ui-test.sh;暫存 repo 沒有它,所以那一項失敗(順便確認缺指令會紅)。
[ "$rc" = 1 ] || bad "缺 ui-test.sh 要失敗(rc=$rc)"
grep -q "^swift test$" "$work/calls" || bad "沒跑 swift test"
grep -q "^xcodebuild build -scheme Purrdr-Package .*ARCHS=arm64" "$work/calls" || bad "package iOS 要只編 arm64:$(cat "$work/calls")"
grep -q "^strings check .derivedData/build$" "$work/calls" || bad "沒跑 strings.sh check"
grep -q "^lockf $work/lock xcodebuild test -scheme PurrdrIOSTests-Package" "$work/calls" || bad "iOS 專用測試要經鎖"
grep -q "通過.*package iOS" "$work/out" || bad "零 warning 要通過:$(cat "$work/out")"
real "a" src/PurrdrDesign/A.swift 2
grep -q "失敗.*package iOS" "$work/out" || bad "有 warning 要失敗:$(cat "$work/out")"
grep -q "^strings check" "$work/calls" && bad "有 warning 就不必往下查字串"

# 只改核心:要編 app(參數比照 ci.yml),warning 不是 0 要失敗。
real "b" src/PurrdrCore/B.swift 0
grep -q "^xcodebuild build -project src/App/Purrdr.xcodeproj -scheme Purrdr -destination generic/platform=iOS Simulator .*ARCHS=arm64" "$work/calls" || bad "只改核心沒有編 app:$(cat "$work/calls")"
grep -q "通過.*App 編譯" "$work/out" || bad "app 編譯零 warning 要通過:$(cat "$work/out")"
real "c" src/PurrdrCore/B.swift 1
grep -q "失敗.*App 編譯" "$work/out" || bad "app 編譯有 warning 要失敗:$(cat "$work/out")"

# --full 實際呼叫 Daily 與 Full;有日常組就不另外編 app。
printf '#!/bin/sh\necho "ui-test $*" >> "$FAKE_LOG"\n' > "$repo/scripts/ui-test.sh"
chmod +x "$repo/scripts/ui-test.sh"
g add -A; g commit -qm ui
real "d" src/PurrdrCore/B.swift 0 --full
grep -qx "ui-test -testPlan Daily" "$work/calls" || bad "--full 沒呼叫 -testPlan Daily:$(cat "$work/calls")"
grep -qx "ui-test -testPlan Full" "$work/calls" || bad "--full 沒呼叫 -testPlan Full:$(cat "$work/calls")"
grep -q "^xcodebuild build -project" "$work/calls" && bad "有日常組就不該重複編 app"

# 建置資料夾:package、app 與 UI 測試共用一份;全部通過後清掉,失敗時留著查,沒用到它的時候不碰。
folders() { find "$repo/.derivedData" -mindepth 1 -maxdepth 1 2>/dev/null | sed 's|.*/||' | sort | tr '\n' ' '; }
rm -rf "$repo/.derivedData"; mkdir -p "$repo/.derivedData/other"
real "g" src/PurrdrCore/B.swift 0
[ "$rc" = 0 ] || bad "建置都通過要以 0 結束(rc=$rc):$(cat "$work/out")"
used="$(grep '^xcodebuild build' "$work/calls" | sed 's/.*-derivedDataPath \([^ ]*\).*/\1/' | sort -u)"
[ "$used" = .derivedData/build ] || bad "package 與 app 要共用 .derivedData/build:$used"
[ "$(folders)" = "other " ] || bad "全部通過後只清自己的建置資料夾:$(folders)"
real "h" src/PurrdrCore/B.swift 1
case " $(folders)" in *" build "*) ;; *) bad "失敗時要留下建置資料夾:$(folders)" ;; esac
real "i" docs/a.md 0
case " $(folders)" in *" build "*) ;; *) bad "沒有建置的驗證不該清建置資料夾:$(folders)" ;; esac
# mutation:失敗也清掉的版本要被抓到。
if sed_mutation "失敗也清建置資料夾" 's/^  if \[ "$failed" = 0 \]; then$/  if true; then/' "$tool" "$work/mut-clean.sh"; then
  cp "$work/mut-clean.sh" "$repo/scripts/verify.sh"; g commit -qam m
  real "j" src/PurrdrCore/B.swift 1
  case " $(folders)" in *" build "*) bad "mutation 沒被擋下:失敗也清建置資料夾" ;; esac
  cp "$tool" "$repo/scripts/verify.sh"; g commit -qam restore
fi
rm -rf "$repo/.derivedData"
[ "$(sed -n 's/^ *-derivedDataPath \([^ ]*\) .*/\1/p' scripts/ui-test.sh)" = .derivedData/build ] || bad "ui-test.sh 要用同一個建置資料夾"

# mutation:--full 沒叫 Full、app 編譯不看 warning。
if sed_mutation "--full 沒叫完整組" 's/-testPlan Full ;;/-testPlan Daily ;;/' "$tool" "$work/mut-full.sh"; then
  cp "$work/mut-full.sh" "$repo/scripts/verify.sh"; g commit -qam m
  real "e" src/PurrdrCore/B.swift 0 --full
  grep -qx "ui-test -testPlan Full" "$work/calls" && bad "mutation 沒被擋下:--full 沒叫完整組"
fi
if sed_mutation "不看 warning" 's/\[ "$count" = 0 \]$/true/' "$tool" "$work/mut-warn.sh"; then
  cp "$work/mut-warn.sh" "$repo/scripts/verify.sh"; g commit -qam m
  real "f" src/PurrdrCore/B.swift 1
  grep -q "通過.*App 編譯" "$work/out" || bad "mutation 沒被擋下:不看 warning"
fi
cp "$tool" "$repo/scripts/verify.sh"; g commit -qam restore

# ── 6. 中斷:結束自己起的子行程(含孫行程),不碰別人的 ──
# 孫行程啟動後把 PID 寫進 FIFO,測試讀到就往下走,不輪詢;15 秒只是卡死時的上限。
mkfifo "$work/started"
exec 9<> "$work/started"
cat > "$work/hang" <<'F'
#!/bin/sh
sleep 300 &
echo $! > "$STARTED"
wait
F
chmod +x "$work/hang"
sleep 300 &
bystander=$!
# 本測試若在背景執行,INT 會被繼承成「忽略」而永遠中斷不了,所以先還原成預設。
interrupted() { # 訊號
  rm -rf "$work/logs"
  set -m
  STARTED="$work/started" VERIFY_RUNNER="$work/hang" VERIFY_LOG_DIR="$work/logs" VERIFY_KILL_GRACE=2 \
    perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash "$repo/scripts/verify.sh" --base HEAD --daily > "$work/out" 2>&1 &
  pid=$!
  set +m
  child=""
  read -r -t 15 child <&9 || bad "子行程沒有啟動"
  kill "-$1" "$pid"
  rc=0; wait "$pid" || rc=$?
}
g checkout -q -- . ; g clean -qfd
for sig in INT TERM; do
  interrupted "$sig"
  [ "$rc" = 130 ] || bad "$sig 中斷要以 130 結束(rc=$rc):$(cat "$work/out")"
  [ -n "$child" ] && ! kill -0 "$child" 2>/dev/null || bad "$sig 中斷後孫行程還在($child)"
  kill -0 "$bystander" 2>/dev/null || bad "$sig 中斷殺到別人的行程"
done
# mutation:中斷時不結束子行程的版本要被抓到。
if sed_mutation "中斷不結束子行程" 's/kill -TERM -- /true /;s/kill -KILL -- /true /' "$tool" "$repo/scripts/verify.sh"; then
  interrupted TERM
  if kill -0 "$child" 2>/dev/null; then
    kill "$child"
  else
    bad "mutation 沒被擋下:中斷不結束子行程"
  fi
fi
kill "$bystander" 2>/dev/null || true
wait "$bystander" 2>/dev/null || true
[ "$fail" -eq 0 ] && echo "OK"
exit "$fail"
