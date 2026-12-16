#!/bin/sh
# scripts/app-environment.sh 與 scripts/scan-archive-for-stage.sh 的守門測試(#882)。
# 本機與 CI 的 app-environment job 都跑:sh scripts/tests/app-environment-test.sh
# 每個案例都要「該過的過、該擋的擋」,所以是用 mutation 驗證守門有效:把 Release 改成 stage 網址或 beta 必須轉紅。
set -u
cd "$(dirname "$0")/../.."

fail=0
pass() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
. scripts/tests/mutation-helper.sh
expect_ok() { name="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else bad "$name(預期通過卻失敗)"; fi; }
expect_fail() { name="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$name(預期失敗卻通過)"; else pass "$name"; fi; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
project="src/App/Purrdr.xcodeproj/project.pbxproj"
# stage 網址不放 repo(#958):測試用假值,經環境變數交給腳本。
stage_url="https://purrdr-backend-stage.example.workers.dev"
export PURRDR_STAGE_BACKEND_URL="$stage_url"

# 1. 目前的專案:Release 是正式、不是 stage
expect_ok "目前的 Release 是 production" sh scripts/app-environment.sh check-release
[ "$(sh scripts/app-environment.sh Release | head -1)" = "PURRDR_APP_ENVIRONMENT=production" ] && pass "Release 環境值" || bad "Release 環境值"

# 1b. 沒設 PURRDR_STAGE_BACKEND_URL 時 beta-settings 失敗;非 https 也失敗
expect_fail "beta 設定:沒設 stage 網址" env -u PURRDR_STAGE_BACKEND_URL sh scripts/app-environment.sh beta-settings
expect_fail "beta 設定:stage 網址不是 https" env PURRDR_STAGE_BACKEND_URL=http://x.example sh scripts/app-environment.sh beta-settings
# repo 內不得出現 stage 完整網址(#958)
if grep -rnE 'purrdr-backend-stage\.[a-z0-9-]+\.workers\.dev' --exclude-dir=.git --exclude-dir=.build --exclude-dir=.derivedData --exclude=app-environment-test.sh . >/dev/null 2>&1; then bad "repo 內含 stage 完整網址"; else pass "repo 內沒有 stage 完整網址"; fi

# 2. beta 設定連 stage、環境是 beta
case "$(sh scripts/app-environment.sh beta-settings)" in
  *PURRDR_APP_ENVIRONMENT=beta*stage*) pass "beta 設定連 stage" ;;
  *) bad "beta 設定連 stage" ;;
esac

# 3. mutation:Release 改成 stage 網址 → 擋
awk -v stage="$stage_url" '
  /PURRDR_BACKEND_URL = / { sub(/"[^"]*"/, "\"" stage "\"") }
  { print }' "$project" > "$work/all-stage.pbxproj"
expect_fail "mutation:Release 的網址是 stage" env PURRDR_PROJECT_FILE="$work/all-stage.pbxproj" sh scripts/app-environment.sh check-release

# 4. mutation:Release 改成 beta → 擋
sed_mutation "fixture mutation 1" 's/PURRDR_APP_ENVIRONMENT = production;/PURRDR_APP_ENVIRONMENT = beta;/' "$project" "$work/beta.pbxproj"
expect_fail "mutation:Release 的環境是 beta" env PURRDR_PROJECT_FILE="$work/beta.pbxproj" sh scripts/app-environment.sh check-release

# 5. mutation:漏設 → 擋(不是剛好一筆就失敗)
grep -v 'PURRDR_BACKEND_URL' "$project" > "$work/missing.pbxproj"
expect_fail "mutation:漏設後台網址" env PURRDR_PROJECT_FILE="$work/missing.pbxproj" sh scripts/app-environment.sh check-release

# 3b. mutation:Release 改成 stage 網址,沒設變數時也靠名稱樣式擋
expect_fail "mutation:Release 是 stage 網址(沒設變數)" env -u PURRDR_STAGE_BACKEND_URL PURRDR_PROJECT_FILE="$work/all-stage.pbxproj" sh scripts/app-environment.sh check-release

# 6. archive 掃描:乾淨的 .app 通過,Info.plist 或執行檔含 stage 網址就擋
app="$work/Clean.app"
mkdir -p "$app"
printf 'binary https://purrdr-backend.lean-lean.workers.dev end' > "$app/Purrdr"
cat > "$app/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Purrdr</string>
<key>CFBundleIdentifier</key><string>com.raychiu.purrdr</string>
<key>PurrdrAppEnvironment</key><string>production</string>
<key>PurrdrBackendURL</key><string>https://purrdr-backend.lean-lean.workers.dev</string>
</dict></plist>
EOF
expect_ok "掃描:乾淨的正式 .app" sh scripts/scan-archive-for-stage.sh "$app"

dirty="$work/DirtyBinary.app"
cp -R "$app" "$dirty"
printf 'binary %s end' "$stage_url" > "$dirty/Purrdr"
expect_fail "掃描:執行檔含 stage 網址" sh scripts/scan-archive-for-stage.sh "$dirty"

dirty="$work/DirtyPlist.app"
cp -R "$app" "$dirty"
sed_mutation "fixture mutation 2" "s|https://purrdr-backend.lean-lean.workers.dev|$stage_url|" "$app/Info.plist" "$dirty/Info.plist"
expect_fail "掃描:Info.plist 含 stage 網址" sh scripts/scan-archive-for-stage.sh "$dirty"

dirty="$work/BetaEnv.app"
cp -R "$app" "$dirty"
sed_mutation "fixture mutation 3" 's|<string>production</string>|<string>beta</string>|' "$app/Info.plist" "$dirty/Info.plist"
expect_fail "掃描:Info.plist 的環境是 beta" sh scripts/scan-archive-for-stage.sh "$dirty"

expect_fail "掃描:沒設變數時,執行檔含 stage 名稱樣式" env -u PURRDR_STAGE_BACKEND_URL sh scripts/scan-archive-for-stage.sh "$work/DirtyBinary.app"
# 設了自訂網域(完整網址不含名稱樣式)時,仍要同時掃名稱樣式 purrdr-backend-stage。
dirty="$work/DirtyNamePattern.app"
cp -R "$app" "$dirty"
printf 'binary https://purrdr-backend-stage.other.example end' > "$dirty/Purrdr"
expect_fail "掃描:自訂 stage 網域時,執行檔仍含 stage 名稱樣式" env PURRDR_STAGE_BACKEND_URL=https://stage.custom.example sh scripts/scan-archive-for-stage.sh "$dirty"
# Beta App 的識別不得出現在正式 build(ADR-0035)。正式 id 是 Beta id 的前綴:乾淨 .app 用正式 id(與 .notification-service、.widgets、App Group)必須通過。
good_ids="$work/GoodIds.app"
cp -R "$app" "$good_ids"
printf 'binary com.raychiu.purrdr com.raychiu.purrdr.notification-service com.raychiu.purrdr.widgets group.com.raychiu.purrdr purrdr:// end' > "$good_ids/Purrdr"
# 執行檔裡有 Beta 字面值是正常的(AppIdentity 的程式碼),不能因此擋下正式 build。
printf 'binary com.raychiu.purrdr.beta purrdr-beta end' > "$good_ids/Purrdr"
expect_ok "掃描:執行檔內含 AppIdentity 的 Beta 字面值仍通過" sh scripts/scan-archive-for-stage.sh "$good_ids"
expect_ok "掃描:正式 id(含前綴相同的擴充、App Group)不被誤判成 Beta" sh scripts/scan-archive-for-stage.sh "$good_ids"
for beta_text in com.raychiu.purrdr.beta com.raychiu.purrdr.beta.notification-service com.raychiu.purrdr.beta.widgets group.com.raychiu.purrdr.beta purrdr-beta://; do
  dirty="$work/BetaId.app"; rm -rf "$dirty"; cp -R "$app" "$dirty"
  printf '<plist>%s</plist>' "$beta_text" > "$dirty/PlugIns.entitlements"
  expect_fail "掃描:設定檔含 Beta 識別 $beta_text" sh scripts/scan-archive-for-stage.sh "$dirty"
done
dirty="$work/BetaBundle.app"; rm -rf "$dirty"; cp -R "$app" "$dirty"
sed_mutation "fixture mutation 4" 's|<string>com.raychiu.purrdr</string>|<string>com.raychiu.purrdr.beta</string>|' "$app/Info.plist" "$dirty/Info.plist"
expect_fail "掃描:Info.plist 的 CFBundleIdentifier 是 Beta id" sh scripts/scan-archive-for-stage.sh "$dirty"
dirty="$work/BetaScheme.app"; rm -rf "$dirty"; cp -R "$app" "$dirty"
sed_mutation "fixture mutation 5" 's|</dict></plist>|<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key><array><string>purrdr-beta</string></array></dict></array></dict></plist>|' "$app/Info.plist" "$dirty/Info.plist"
expect_fail "掃描:Info.plist 註冊了 purrdr-beta scheme" sh scripts/scan-archive-for-stage.sh "$dirty"
dirty="$work/OtherBundle.app"; rm -rf "$dirty"; cp -R "$app" "$dirty"
sed_mutation "fixture mutation 6" 's|<string>com.raychiu.purrdr</string>|<string>com.raychiu.purrdr.other</string>|' "$app/Info.plist" "$dirty/Info.plist"
expect_fail "掃描:CFBundleIdentifier 不是恰好的正式 id" sh scripts/scan-archive-for-stage.sh "$dirty"
# mutation:把掃描的 Beta 規則拿掉,上面的 Beta 案例必須因此「通過」(證明斷言不是恆真)。
sed_mutation "fixture mutation 7" '/Beta App 的識別不得出現/,/^fi$/d' scripts/scan-archive-for-stage.sh "$work/scan-no-beta.sh"
dirty="$work/BetaId2.app"; rm -rf "$dirty"; cp -R "$app" "$dirty"; printf '<plist>com.raychiu.purrdr.beta</plist>' > "$dirty/PlugIns.entitlements"
expect_ok "mutation:拿掉 Beta 識別規則後,含 Beta id 的 app 竟然通過(=規則確實是它在擋)" sh "$work/scan-no-beta.sh" "$dirty"
expect_fail "掃描:路徑不存在" sh scripts/scan-archive-for-stage.sh "$work/nope.app"

# 7. Beta 設定(ADR-0035):環境是 beta、網址是占位(不是正式網址、也不是 stage),Plus 關閉
expect_ok "目前的 Beta 設定通過 check-beta" sh scripts/app-environment.sh check-beta
[ "$(sh scripts/app-environment.sh Beta | head -1)" = "PURRDR_APP_ENVIRONMENT=beta" ] && pass "Beta 環境值" || bad "Beta 環境值"
[ "$(sh scripts/plus-enabled.sh Beta)" = "NO" ] && pass "Beta 的 Purrdr Plus 關閉" || bad "Beta 的 Purrdr Plus 關閉"
expect_ok "Release 仍是 production(多了 Beta 設定不影響)" sh scripts/app-environment.sh check-release
# mutation:只改 name = Beta 那一組 buildSettings(先緩衝整組,看到 name 再決定要不要改)
beta_block_edit() {
  awk -v from="$1" -v to="$2" '
    /^\t\t[0-9A-F]+ \/\* [A-Za-z]+ \*\/ = \{$/ { buf = $0 "\n"; grouping = 1; next }
    grouping { buf = buf $0 "\n"; if ($0 ~ /^\t\t\};$/) { if (buf ~ /name = Beta;/ && buf ~ /PURRDR_APP_ENVIRONMENT/) gsub(from, to, buf); printf "%s", buf; grouping = 0 } ; next }
    { print }' "$project"
}
beta_block_edit 'PURRDR_APP_ENVIRONMENT = beta;' 'PURRDR_APP_ENVIRONMENT = production;' > "$work/beta-prod-env.pbxproj"
expect_fail "mutation:Beta 的環境是 production" env PURRDR_PROJECT_FILE="$work/beta-prod-env.pbxproj" sh scripts/app-environment.sh check-beta
beta_block_edit 'https://beta-backend-url-not-set.invalid' 'https://purrdr-backend.lean-lean.workers.dev' > "$work/beta-prod-url.pbxproj"
expect_fail "mutation:Beta 的網址是正式網址" env PURRDR_PROJECT_FILE="$work/beta-prod-url.pbxproj" sh scripts/app-environment.sh check-beta
beta_block_edit 'https://beta-backend-url-not-set.invalid' "$stage_url" > "$work/beta-stage-url.pbxproj"
expect_fail "mutation:Beta 的網址寫進 stage 網址" env PURRDR_PROJECT_FILE="$work/beta-stage-url.pbxproj" sh scripts/app-environment.sh check-beta
grep -v 'PURRDR_BACKEND_URL = "https://beta-backend' "$project" > "$work/beta-no-url.pbxproj"
expect_fail "mutation:Beta 漏設後台網址" env PURRDR_PROJECT_FILE="$work/beta-no-url.pbxproj" sh scripts/app-environment.sh check-beta

exit "$fail"
