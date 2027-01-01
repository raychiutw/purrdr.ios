#!/usr/bin/env bash
# 驗證指令(#1679):依與基準分支的差異決定要跑哪些檢查,並執行。「改了什麼要跑什麼」只寫在這裡(plan_file)。
# 用法:scripts/verify.sh [--base <ref>] [--list] [--daily] [--full]
#   --list        只列出要跑的檢查與原因,不執行
#   --base <ref>  比較基準(取它與 HEAD 的 merge-base);沒給時在 master 與 integration/* 裡找最近的分岔點,
#                 找不到唯一答案就要求指定
#   --daily       加跑 UI 日常組(只改核心,但行為會經 Demo 或假主機出現在畫面上時用)
#   --full        加跑 UI 日常組與完整組(整合分支的票全部做完時,以及往 master 的 PR 前)
#   scripts/verify.sh --plan [--daily] [--full] [--ci]   從 stdin 讀檔案清單,只印「檢查<TAB>原因」(決定規則本身;測試與 scripts/ci-plan.sh 用)
#                 --ci:CI 不跑 UI 測試,所以有日常組時仍列出 app 編譯
# 改動的檔案含未提交與未追蹤的。任一檢查失敗就以 1 結束(其餘照跑完);用法錯誤是 2。紀錄在 .tdd-logs/verify/。
#
# 規則(取聯集:一個檔案命中幾條就跑幾條的全部;沒有任何位置規則認得的檔案全跑;完整組只有 --full):
#   GLOSSARY.md、README.md、LICENSE、.gitignore            不跑(沒有測試讀它們)
#   AGENTS.md、DESIGN.md、NOTICE、docs/                     swift test(守門測試會讀)
#   CHANGELOG.md                                            swift test、工作流程守門
#   src/PurrdrFeatures、src/PurrdrDesign                    swift test、package iOS、app 編譯、iOS 專用測試、日常組
#   src/App、src/PurrdrDemo                                 swift test、package iOS、app 編譯、日常組
#   src/ 的 Core、AgentFeatures、SSH、HTTPS、               swift test、package iOS、app 編譯、iOS 專用測試
#     NotificationContent(iOS 專用測試直接或間接依賴的 target)
#   tests/PurrdrUITests                                    swift test、日常組
#   tests/PurrdrIOSTests                                   swift test、iOS 專用測試;Package.swift 另加腳本測試
#   tests/PurrdrTestSupport                                swift test、package iOS、iOS 專用測試
#   其他單元測試                                           swift test
#   Package.swift                                          swift test、腳本測試(依賴守門)、package iOS、app 編譯、
#                                                          iOS 專用測試、日常組
#   vendor/                                                swift test、package iOS
#   scripts/、.github/                                     腳本測試、swift test(守門會掃);workflow 與它們的
#                                                          守門腳本另加工作流程守門;strings.* 另加 package iOS
#   檔名含 LaunchFlag(疊加)                                swift test、package iOS、日常組
#   *.pbxproj(疊加)                                        腳本測試、工作流程守門
#   tests/PurrdrUITests 裡符號連結指到的檔案(疊加)         swift test、日常組
# 有日常組時(含 --daily、--full)不另外編 app:跑 UI 測試本來就要建置它。
#
# 執行:swift test 與腳本測試(含工作流程守門)同時跑,接著 package iOS 編譯、app 編譯,最後依序用模擬器
# (iOS 專用測試、日常組、完整組;經 /tmp/purrdr-uitest.lock 排隊,不與本次的建置同時)。
# 建置資料夾:package iOS、app 與 UI 測試共用 .derivedData/build(相依套件只編一份),iOS 專用測試用 .derivedData/ios。
# 有建置的驗證全部通過後清掉這兩個;有失敗就留著查,下次也能接著用。swift test 的 .build 不清。
# 共用的代價:同一個 worktree 跑驗證時,不要另外單獨跑 scripts/ui-test.sh。
# 環境變數:PURRDR_SIM_NAME(預設 iPhone 17)。測試用:VERIFY_RUNNER(以「$VERIFY_RUNNER <檢查>」取代實際指令)、
# VERIFY_LOCK(鎖檔)、VERIFY_LOG_DIR(紀錄資料夾)、VERIFY_KILL_GRACE(中斷後等幾秒才 KILL)。
set -euo pipefail

all_checks="swift-test script-tests workflow-guards package-ios app-build ios-tests ui-daily ui-full"

die() { echo "verify: $1" >&2; exit 2; }

title() {
  case "$1" in
    swift-test) echo "swift test" ;;
    script-tests) echo "腳本測試" ;;
    workflow-guards) echo "工作流程守門" ;;
    package-ios) echo "package iOS 編譯、零 warning、String Catalog" ;;
    app-build) echo "App 編譯、零 warning" ;;
    ios-tests) echo "iOS 專用測試" ;;
    ui-daily) echo "UI 日常組" ;;
    ui-full) echo "UI 完整組" ;;
  esac
}

# ── 決定規則(只看檔案路徑、旗標與 UI 測試的符號連結清單)──

# add <原因> <檢查…>:併進這個檔案的 need(聯集);同一檢查的原因取先加的那條。
add() {
  local label="$1" check
  shift
  for check in "$@"; do
    case " $need " in *" $check "*) ;; *) need="$need $check"; eval "why_${check//-/_}=\$label" ;; esac
  done
}

# 一個檔案要跑哪些檢查:設定 need(空白分隔)與 why_<檢查>。$2 是 UI 測試符號連結指到的路徑(前後有換行)。
plan_file() {
  need=""
  # 疊加規則:不管檔案在哪裡都算。
  case "$1" in *LaunchFlag*) add "啟動旗標" swift-test package-ios ui-daily ;; esac
  case "$1" in *.pbxproj) add "app 專案設定" script-tests workflow-guards ;; esac
  case "$2" in *"
$1
"*) add "編進 UI 測試的符號連結" swift-test ui-daily ;; esac
  # 位置規則:只命中一條。
  case "$1" in
    GLOSSARY.md|README.md|LICENSE|.gitignore) ;;
    CHANGELOG.md) add "版本說明" swift-test workflow-guards ;;
    AGENTS.md|DESIGN.md|NOTICE|docs/*) add "守門測試會讀的文件" swift-test ;;
    Package.swift) add "套件宣告" swift-test script-tests package-ios app-build ios-tests ui-daily ;;
    src/PurrdrFeatures/*|src/PurrdrDesign/*) add "改到畫面與 UIKit 行為" swift-test package-ios app-build ios-tests ui-daily ;;
    src/App/*|src/PurrdrDemo/*) add "改到畫面" swift-test package-ios app-build ui-daily ;;
    src/PurrdrCore/*|src/PurrdrAgentFeatures/*|src/PurrdrSSH/*|src/PurrdrHTTPS/*|src/PurrdrNotificationContent/*)
      add "核心" swift-test package-ios app-build ios-tests ;;
    tests/PurrdrUITests/*) add "UI 測試" swift-test ui-daily ;;
    tests/PurrdrIOSTests/Package.swift) add "iOS 專用測試套件宣告" swift-test script-tests ios-tests ;;
    tests/PurrdrIOSTests/*) add "iOS 專用測試" swift-test ios-tests ;;
    tests/PurrdrTestSupport/*) add "測試支援" swift-test package-ios ios-tests ;;
    tests/PurrdrCoreTests/*|tests/PurrdrFeaturesTests/*) add "單元測試" swift-test ;;
    vendor/*) add "主機協定的同步副本" swift-test package-ios ;;
    .github/*|scripts/check-*-workflow.sh|scripts/workflow-*|scripts/app-environment.sh|scripts/plus-enabled.sh|scripts/changelog-section.sh|scripts/marketing-version.sh)
      add "CI 與工作流程" script-tests workflow-guards swift-test ;;
    scripts/strings.*) add "字串表腳本" script-tests swift-test package-ios ;;
    scripts/*) add "腳本" script-tests swift-test ;;
    *) add "不認得的檔案,全跑" swift-test script-tests workflow-guards package-ios app-build ios-tests ui-daily ;;
  esac
}

# UI 測試資料夾裡每個符號連結的目標(相對 repo 根目錄),一行一個。
ui_link_targets() {
  local root link target dir
  root="$(cd "$(dirname "$0")/.." && pwd -P)"
  for link in "$root"/tests/PurrdrUITests/*; do
    [ -L "$link" ] || continue
    target="$(readlink "$link")"
    dir="$(cd "$(dirname "$link")" && cd "$(dirname "$target")" 2>/dev/null && pwd -P)" || continue
    printf '%s\n' "${dir#"$root"/}/$(basename "$target")"
  done
}

# stdin 讀檔案清單,依 all_checks 的順序印「檢查<TAB>原因」。引數:daily(0/1) full(0/1) ci(0/1)。
plan() {
  local daily="$1" full="$2" ci="$3" file check need var links daily_reason=""
  links="
$(ui_link_targets)
"
  for check in $all_checks; do
    var="${check//-/_}"
    eval "first_$var=''; count_$var=0"
  done
  while IFS= read -r file || [ -n "$file" ]; do
    [ -n "$file" ] || continue
    plan_file "$file" "$links"
    for check in $need; do
      var="${check//-/_}"
      eval "[ -n \"\$first_$var\" ] || first_$var=\"\$why_$var:\$file\"; count_$var=\$((count_$var + 1))"
    done
  done
  if [ "$count_ui_daily" -gt 0 ] || [ "$daily" = 1 ] || [ "$full" = 1 ]; then daily_reason=1; fi
  for check in $all_checks; do
    var="${check//-/_}"
    local first count reason=""
    eval "first=\$first_$var; count=\$count_$var"
    if [ "$count" -gt 0 ]; then
      reason="$first"
      if [ "$count" -gt 1 ]; then reason="$reason 等 $count 個檔案"; fi
    fi
    case "$check" in
      ui-daily)
        if [ -z "$reason" ] && [ "$daily" = 1 ]; then reason="--daily"; fi
        if [ -z "$reason" ] && [ "$full" = 1 ]; then reason="--full(完整組不含日常組的測試)"; fi ;;
      ui-full) if [ "$full" = 1 ]; then reason="--full"; fi ;;
    esac
    # 跑日常組本來就會建置 app(CI 不跑日常組,所以不省)。
    if [ "$ci" = 0 ] && [ "$check" = app-build ] && [ -n "$daily_reason" ]; then continue; fi
    if [ -n "$reason" ]; then printf '%s\t%s\n' "$check" "$reason"; fi
  done
}

# ── 基準與改動的檔案 ──

# 沒給 --base 時:HEAD 與 master、各整合分支的 merge-base 裡,取唯一一個「包含其他所有分岔點」的。
default_base() {
  local current refs ref mb bases="" best="" candidate other ok
  current="$(git symbolic-ref -q --short HEAD || true)"
  refs="$(git for-each-ref --format='%(refname)' refs/remotes/origin/master 'refs/remotes/origin/integration' refs/heads/master 'refs/heads/integration')"
  for ref in $refs; do
    # 自己那條本機分支的 merge-base 就是 HEAD,算下去會什麼都不跑。
    [ "$ref" != "refs/heads/$current" ] || continue
    case "$ref" in
      */master) ;;
      *)
        # 整合分支本身的改動要對 master 算;自己(含遠端那份)不能當自己的基準。
        case "$current" in integration/*) continue ;; esac
        # 已經包含 HEAD 的整合分支(票合進去了)算出來的分岔點是 HEAD,會什麼都不跑。
        ! git merge-base --is-ancestor HEAD "$ref" || continue ;;
    esac
    mb="$(git merge-base HEAD "$ref")" || continue
    bases="$bases $mb"
  done
  [ -n "$bases" ] || die "找不到 master 或整合分支,請給 --base <ref>"
  for candidate in $bases; do
    ok=1
    for other in $bases; do
      git merge-base --is-ancestor "$other" "$candidate" || { ok=0; break; }
    done
    if [ "$ok" = 1 ]; then best="$candidate"; break; fi
  done
  [ -n "$best" ] || die "算不出唯一的基準(有多個不相干的分岔點),請給 --base <ref>"
  echo "$best"
}

changed_files() {
  git -c core.quotePath=false diff --name-only --no-renames "$1" -- &&
    git -c core.quotePath=false ls-files --others --exclude-standard
}

# ── 執行 ──

derived=.derivedData
spm="$HOME/Library/Caches/purrdr-spm"
sim="${PURRDR_SIM_NAME:-iPhone 17}"
lock="${VERIFY_LOCK:-/tmp/purrdr-uitest.lock}"

# 每項檢查的實際指令。這裡在 if／|| 之下執行,set -e 無效,所以一律用 && 串接。
run_check() {
  if [ -n "${VERIFY_RUNNER:-}" ]; then "$VERIFY_RUNNER" "$1"; return; fi
  case "$1" in
    swift-test) swift test ;;
    script-tests) run_script_tests ;;
    workflow-guards) run_workflow_guards ;;
    package-ios) run_package_ios ;;
    app-build) run_app_build ;;
    ios-tests)
      (cd tests/PurrdrIOSTests && lockf "$lock" xcodebuild test -scheme PurrdrIOSTests-Package \
        -destination "platform=iOS Simulator,name=$sim" -derivedDataPath "../../$derived/ios" \
        -skipPackagePluginValidation -collect-test-diagnostics never -parallel-testing-enabled NO \
        -clonedSourcePackagesDirPath "$spm") ;;
    ui-daily) scripts/ui-test.sh -testPlan Daily ;;
    ui-full) scripts/ui-test.sh -testPlan Full ;;
  esac
}

run_script_tests() {
  local t failed=""
  for t in scripts/tests/*-test.sh scripts/tests/*-test.rb; do
    [ -f "$t" ] || continue
    echo "=== $t ==="
    case "$t" in
      *.rb) ruby "$t" || failed="$failed $t" ;;
      *) sh "$t" || failed="$failed $t" ;;
    esac
  done
  [ -z "$failed" ] || { echo "失敗:$failed"; return 1; }
}

# 與 ci.yml 的 ubuntu job 同一組。
run_workflow_guards() {
  local rc=0 value version
  scripts/app-environment.sh check-release || rc=1
  scripts/check-production-workflow.sh || rc=1
  scripts/check-beta-workflow.sh || rc=1
  value="$(scripts/plus-enabled.sh Release)" && [ "$value" = NO ] || { echo "Release 的 PURRDR_PLUS_ENABLED 必須是 NO"; rc=1; }
  version="$(scripts/marketing-version.sh HEAD)" && scripts/changelog-section.sh "$version" > /dev/null || { echo "CHANGELOG.md 缺目前版本的段落"; rc=1; }
  return "$rc"
}

# $1 是 result bundle;warning 不是 0 就失敗(跟 ci.yml 一樣數 result bundle)。
no_warnings() {
  local json count
  json="$(xcrun xcresulttool get build-results --path "$1")" &&
    count="$(printf '%s' "$json" | jq '.warningCount')" &&
    echo "warningCount=$count" &&
    printf '%s' "$json" | jq -r '.warnings[]?.message' &&
    [ "$count" = 0 ]
}

# 為模擬器編譯並要求零 warning。$1 是 result bundle 的名稱,其餘是 xcodebuild 的參數。
build_for_simulator() {
  local result="$derived/build/$1.xcresult"
  shift
  rm -rf "$result" &&
    xcodebuild build "$@" -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath "$derived/build" -resultBundlePath "$result" -skipPackagePluginValidation \
      -clonedSourcePackagesDirPath "$spm" ARCHS=arm64 &&
    no_warnings "$result"
}

run_package_ios() {
  build_for_simulator package -scheme Purrdr-Package SWIFT_EMIT_LOC_STRINGS=YES &&
    scripts/strings.sh check "$derived/build"
}

run_app_build() { build_for_simulator app -project src/App/Purrdr.xcodeproj -scheme Purrdr; }

# 每項檢查在自己的行程群組(set -m),中斷時只結束這些群組,不碰別人的 xcodebuild。
running=""   # 進行中的「pid:檢查」
failed=0
summary=""

start_check() {
  local name="$1"
  echo "▶ $(title "$name")(紀錄:$log_dir/$name.log)"
  set -m
  ( set +m; run_check "$name" ) > "$log_dir/$name.log" 2>&1 < /dev/null &
  local pid=$!
  set +m
  running="$running $pid:$name"
}

record() { summary="$summary$(printf '%s\t%s(%s)' "$1" "$(title "$2")" "$log_dir/$2.log")
"; }

wait_checks() {
  local entry pid name rc
  for entry in $running; do
    pid="${entry%%:*}"; name="${entry#*:}"
    rc=0; wait "$pid" || rc=$?
    running="${running# $entry}"   # 收完的就拿掉,中斷時只處理還在跑的
    if [ "$rc" = 0 ]; then
      echo "✔ $(title "$name") 通過"
      record "通過" "$name"
    else
      echo "✘ $(title "$name") 失敗(結束碼 $rc,紀錄:$log_dir/$name.log)"
      record "失敗(結束碼 $rc)" "$name"
      failed=1
    fi
  done
}

interrupt() {
  trap '' HUP INT TERM
  local entry pid i alive grace="${VERIFY_KILL_GRACE:-10}"
  for entry in $running; do kill -TERM -- "-${entry%%:*}" 2>/dev/null || true; done
  i=0
  while [ "$i" -lt $((grace * 10)) ]; do
    alive=0
    for entry in $running; do kill -0 -- "-${entry%%:*}" 2>/dev/null && alive=1; done
    [ "$alive" = 1 ] || break
    sleep 0.1; i=$((i + 1))
  done
  for entry in $running; do kill -KILL -- "-${entry%%:*}" 2>/dev/null || true; done
  echo "verify: 已中斷,結束了進行中的檢查:$(for entry in $running; do printf ' %s' "${entry#*:}"; done)(紀錄在 $log_dir)" >&2
  exit 130
}

main() {
  local base="" list=0 daily=0 full=0 plan_only=0 ci=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --base) [ $# -ge 2 ] && [ -n "$2" ] || die "--base 要接 ref"; base="$2"; shift ;;
      --list) list=1 ;;
      --daily) daily=1 ;;
      --full) full=1 ;;
      --plan) plan_only=1 ;;
      --ci) ci=1 ;;
      -h|--help) sed -n '/^set -euo/q;2,$p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
      *) die "不認得的參數 $1(--help 看用法)" ;;
    esac
    shift
  done
  if [ "$plan_only" = 1 ]; then plan "$daily" "$full" "$ci"; return; fi
  [ "$ci" = 0 ] || die "--ci 只能搭配 --plan"

  cd "$(dirname "$0")/.."
  local mb files planned count=0
  if [ -n "$base" ]; then
    mb="$(git merge-base HEAD "$base")" || die "基準 $base 無效,或與 HEAD 沒有共同祖先"
  else
    mb="$(default_base)"
  fi
  files="$(changed_files "$mb")" || die "讀不到與基準的差異"
  [ -z "$files" ] || count="$(printf '%s\n' "$files" | sort -u | wc -l | tr -d ' ')"
  planned="$(printf '%s\n' "$files" | sort -u | plan "$daily" "$full" 0)"

  echo "基準 $(git log -1 --format='%h %s' "$mb"),改動 $count 個檔案(含未提交與未追蹤)"
  if [ -z "$planned" ]; then
    echo "沒有需要跑的檢查,沒有執行任何東西"
    return 0
  fi
  local name reason
  while IFS="$(printf '\t')" read -r name reason; do
    echo "  $(title "$name"):$reason"
  done <<EOF
$planned
EOF
  if [ "$full" = 1 ]; then echo "  (往 master 的 PR 另要在 iPad 目的地跑 IPad* 類別,本指令不含)"; fi
  local selected
  selected=" $(printf '%s\n' "$planned" | cut -f1 | tr '\n' ' ')"
  has() { case "$selected" in *" $1 "*) return 0 ;; esac; return 1; }
  if ! has ui-daily && printf '%s\n' "$files" | grep -qE '^src/Purrdr(Core|AgentFeatures|SSH|HTTPS|NotificationContent)/'; then
    echo "  提示:改了核心但沒有跑 UI;行為會經 Demo 或假主機出現在畫面上就加 --daily"
  fi
  [ "$list" = 0 ] || return 0

  log_dir="${VERIFY_LOG_DIR:-.tdd-logs/verify/$(date +%Y%m%d-%H%M%S)-$$}"
  mkdir -p "$log_dir"
  [ -z "${VERIFY_RUNNER:-}" ] || echo "注意:VERIFY_RUNNER 有設定,跑的是替身指令"
  trap interrupt HUP INT TERM

  # 第一批同時跑(只有 swift test 是建置,同時建置不超過 2 個),之後一項一項跑。
  for name in swift-test script-tests workflow-guards; do
    if has "$name"; then start_check "$name"; fi
  done
  wait_checks
  for name in package-ios app-build ios-tests ui-daily ui-full; do
    has "$name" || continue
    start_check "$name"
    wait_checks
  done

  echo
  echo "結果:"
  printf '%s' "$summary"
  if [ "$failed" = 0 ]; then
    echo "全部通過"
    if [ -z "${VERIFY_RUNNER:-}" ]; then
      case "$selected" in *" package-ios "*|*" app-build "*|*" ios-tests "*|*" ui-"*) rm -rf "$derived/build" "$derived/ios" ;; esac
    fi
  else
    echo "有檢查失敗"
  fi
  return "$failed"
}

main "$@"
