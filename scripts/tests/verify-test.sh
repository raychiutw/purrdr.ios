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
S=swift-test; G=workflow-guards; T=script-tests; P=package-ios; I=ios-tests; D=ui-daily
all="$S $T $G $P $I $D"
cat > "$work/table" <<EOF
GLOSSARY.md|
README.md|
AGENTS.md|$S
DESIGN.md|$S
NOTICE|$S
docs/adr/0001-x.md|$S
docs/site/purrdr/index.html|$S
CHANGELOG.md|$S $G
src/PurrdrCore/HostSyncJournal.swift|$S $P
src/PurrdrHTTPS/RelayTransport.swift|$S $P
src/PurrdrCore/ChatPositioning.swift|$S $P $I
src/PurrdrAgentFeatures/ComposerRules.swift|$S $P $I
src/PurrdrFeatures/HostServiceAccess.swift|$S $P $I $D
src/PurrdrDesign/Colors.swift|$S $P $I $D
src/App/Purrdr/PurrdrApp.swift|$S $P $D
src/App/Purrdr/Localizable.xcstrings|$S $P $D
src/App/Purrdr.xcodeproj/project.pbxproj|$S $T $G $P $D
src/PurrdrDemo/DemoHost.swift|$S $P $D
src/PurrdrCore/LaunchFlag.swift|$S $P $D
tests/PurrdrUITests/ConversationUITests.swift|$S $D
tests/PurrdrIOSTests/Tests/ChatSelfSizingTests.swift|$S $I
tests/PurrdrTestSupport/FakeHost.swift|$S $P $I
tests/PurrdrCoreTests/MarkdownTests.swift|$S
Package.swift|$S $P $I $D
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
[ "$(: | plan)" = "" ] || bad "沒有改動不該有檢查"
[ "$(: | plan --daily)" = "$D" ] || bad "--daily 要能手動加日常組"
[ "$(printf 'src/PurrdrCore/A.swift\n' | plan --daily)" = "$S $P $D" ] || bad "核心加 --daily"
[ "$(printf 'src/PurrdrCore/A.swift\n' | plan --full)" = "$S $P $D ui-full" ] || bad "--full 要含日常組與完整組"
[ "$(printf 'docs/a.md\nsrc/PurrdrCore/A.swift\n' | plan)" = "$S $P" ] || bad "多個檔案要取聯集"
printf 'src/PurrdrCore/A.swift\nsrc/PurrdrCore/B.swift' | bash "$tool" --plan | grep -q "A.swift 等 2 個檔案" || bad "原因要列出檔案與數量(最後一行沒換行也算)"

# ── 2. 規則的 mutation:每個改壞的版本都要讓表格抓到 ──
mut() {
  sed_mutation "$1" "$2" "$tool" "$work/mut.sh" || return 0
  [ -n "$(table_mismatches "$work/mut.sh")" ] || bad "mutation 沒被擋下:$1"
}
mut "Features 不跑日常組" 's/need="$ui ios-tests"/need="swift-test package-ios ios-tests"/'
mut "Features 不跑 iOS 測試" 's/need="$ui ios-tests"/need="$ui"/'
mut "文件不跑 swift test" 's/need="swift-test"; why="守門測試會讀的文件"/need=""; why="x"/'
mut "不認得的檔案不全跑" 's/need="swift-test script-tests workflow-guards package-ios ios-tests ui-daily"; why="不認得/need="swift-test"; why="不認得/'
mut "CI 不跑工作流程守門" 's/need="script-tests workflow-guards swift-test"/need="script-tests swift-test"/'
mut "核心聊天不跑 iOS 測試" 's/need="swift-test package-ios ios-tests"; why="核心/need="swift-test package-ios"; why="核心/'
mut "UI 測試不跑日常組" 's/need="swift-test ui-daily"/need="swift-test"/'
mut "啟動旗標規則被拿掉" 's/\*LaunchFlag\*)/*NoSuchFlag*)/'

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
  xcrun) printf '{"warningCount":%s,"warnings":[]}' "${FAKE_WARNINGS:-0}" ;;
  lockf) shift; exec "$@" ;;
esac
F
chmod +x "$bin/fake"
for n in swift xcodebuild xcrun lockf; do cp "$bin/fake" "$bin/$n"; done
printf '#!/bin/sh\necho "strings $*" >> "$FAKE_LOG"\n' > "$repo/scripts/strings.sh"
chmod +x "$repo/scripts/strings.sh"
real() {
  : > "$work/calls"; rm -rf "$work/logs"; rc=0
  printf '%s\n' "$1" > "$repo/$2"
  PATH="$bin:$PATH" FAKE_LOG="$work/calls" FAKE_WARNINGS="$3" VERIFY_LOCK="$work/lock" VERIFY_LOG_DIR="$work/logs" \
    bash "$repo/scripts/verify.sh" --base HEAD > "$work/out" 2>&1 || rc=$?
}
g add -A; g commit -qm fakes
mkdir -p "$repo/src/PurrdrDesign"
real "a" src/PurrdrDesign/A.swift 0
# 日常組走 scripts/ui-test.sh;暫存 repo 沒有它,所以那一項失敗(順便確認缺指令會紅)。
[ "$rc" = 1 ] || bad "缺 ui-test.sh 要失敗(rc=$rc)"
grep -q "^swift test$" "$work/calls" || bad "沒跑 swift test"
grep -q "^xcodebuild build -scheme Purrdr-Package .*ARCHS=arm64" "$work/calls" || bad "package iOS 要只編 arm64:$(cat "$work/calls")"
grep -q "^strings check .derivedData/package$" "$work/calls" || bad "沒跑 strings.sh check"
grep -q "^lockf $work/lock xcodebuild test -scheme PurrdrIOSTests-Package" "$work/calls" || bad "iOS 專用測試要經鎖"
grep -q "通過.*package iOS" "$work/out" || bad "零 warning 要通過:$(cat "$work/out")"
real "a" src/PurrdrDesign/A.swift 2
grep -q "失敗.*package iOS" "$work/out" || bad "有 warning 要失敗:$(cat "$work/out")"
grep -q "^strings check" "$work/calls" && bad "有 warning 就不必往下查字串"

# ── 6. 中斷:結束自己起的子行程(含孫行程),不碰別人的 ──
cat > "$work/hang" <<'F'
#!/bin/sh
sleep 300 &
echo $! >> "$FAKE_LOG"
wait
F
chmod +x "$work/hang"
sleep 300 &
bystander=$!
interrupted() { # 訊號
  : > "$work/calls"; rm -rf "$work/logs"
  set -m
  FAKE_LOG="$work/calls" VERIFY_RUNNER="$work/hang" VERIFY_LOG_DIR="$work/logs" VERIFY_KILL_GRACE=2 \
    bash "$repo/scripts/verify.sh" --base HEAD --daily > "$work/out" 2>&1 &
  pid=$!
  set +m
  i=0
  until [ -s "$work/calls" ]; do i=$((i + 1)); [ "$i" -le 300 ] || break; sleep 0.1; done
  child="$(head -1 "$work/calls")"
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
