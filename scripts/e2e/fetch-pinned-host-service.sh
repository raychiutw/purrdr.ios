#!/usr/bin/env bash
# 取 vendor/purrdr-host/VERSION 記的主機服務執行檔(主機端 Release 的預編譯檔),核對雜湊與版本,
# 路徑寫進 $GITHUB_OUTPUT 的 path。CI(ci.yml 的 mac job)與手動的 E2E workflow 共用。
# 需要:gh 與 GH_TOKEN、RUNNER_TEMP、GITHUB_OUTPUT;DRY_RUN_ID_VARIABLE 可省略。
set -euo pipefail
version="$(sed -n 's/^host_service_version=//p' vendor/purrdr-host/VERSION)"
case "$(uname -m)" in
  arm64) target="aarch64-apple-darwin" ;;
  *) target="x86_64-apple-darwin" ;;
esac
asset="purrdr-host-service-$target.tar.gz"
mkdir -p "$RUNNER_TEMP/host"
# 主機端還沒發 Release 時改用試跑 artifact:run ID 由變數 PURRDR_HOST_DRY_RUN_RUN_ID 或檔案 scripts/e2e/host-dry-run-run-id 指定(變數優先;都沒有就用 Release)。
dry_run_id="${DRY_RUN_ID_VARIABLE:-}"
if [ -z "$dry_run_id" ] && [ -f scripts/e2e/host-dry-run-run-id ]; then
  dry_run_id="$(grep -E '^[0-9]+$' scripts/e2e/host-dry-run-run-id | head -n 1 || true)"
fi
if [ -n "$dry_run_id" ]; then
  echo "使用主機端試跑 artifact(run $dry_run_id)"
  gh run download "$dry_run_id" -R raychiutw/purrdr.host -n "host-service-$target" -D "$RUNNER_TEMP/host/dry-run"
  found="$(find "$RUNNER_TEMP/host/dry-run" -name purrdr-host-service -type f | head -n 1)"
  if [ -z "$found" ]; then
    found="$(find "$RUNNER_TEMP/host/dry-run" -name '*.tar.gz' -type f | head -n 1)"
    tar -xzf "$found" -C "$RUNNER_TEMP/host"
  else
    cp "$found" "$RUNNER_TEMP/host/purrdr-host-service"
  fi
else
  gh release download "host-service-v$version" -R raychiutw/purrdr.host -p "$asset" -p SHA256SUMS -D "$RUNNER_TEMP/host"
  (cd "$RUNNER_TEMP/host" && grep " $asset\$" SHA256SUMS | shasum -a 256 -c -)
  tar -xzf "$RUNNER_TEMP/host/$asset" -C "$RUNNER_TEMP/host"
fi
binary="$RUNNER_TEMP/host/purrdr-host-service"
chmod +x "$binary"
"$binary" --version
test "$("$binary" --version)" = "purrdr-host-service $version"
echo "path=$binary" >> "$GITHUB_OUTPUT"
