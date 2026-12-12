#!/bin/sh
# 從後台 repo raychiutw/purrdr.server(公開)建出中繼程式與版本,放進 app 打包用的資源資料夾。
#
#   scripts/sync-purrdr-relay.sh [ref]    以 ref(branch、tag 或 commit,預設 master)解析成 commit SHA,在暫存資料夾 npm ci 後跑 `npm run build:relay`
#   scripts/sync-purrdr-relay.sh --check  依 src/PurrdrFeatures/Resources/relay/VERSION 記的 commit 重新建置比對,不同就 exit 1(CI 跑,需要 node)
#
# 產出(src/PurrdrFeatures/Resources/relay/):index.js(中繼程式)、manifest.json(版本與上傳 metadata)、VERSION(來源 commit 與中繼版本);
# 同資料夾的 LICENSE 與 SOURCE.md(打包進 index.js 的 jose 的授權)是手寫的,本腳本不動。
# 不要手改;中繼改版在 purrdr.server 升 relay/version.json 並合併,再跑本腳本(purrdr.server#ADR-0021、purrdr.ios#1311)。
# PURRDR_SERVER_REPO 可改來源(本機路徑或網址),預設 GitHub。
set -eu

repo="${PURRDR_SERVER_REPO:-https://github.com/raychiutw/purrdr.server}"
root="$(cd "$(dirname "$0")/.." && pwd)"
relative_out="src/PurrdrFeatures/Resources/relay"
version_file="$root/$relative_out/VERSION"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# 把 ref 解析成完整的 commit SHA。
resolve() {
    case "$1" in
        *[!0-9a-f]* | "") ;;
        *) if [ "${#1}" -eq 40 ]; then echo "$1"; return; fi ;;
    esac
    sha="$(git ls-remote "$repo" "$1" "refs/heads/$1" "refs/tags/$1" | awk 'NR==1 { print $1 }')"
    echo "$sha"
}

# 建出 commit $1 的中繼產物,寫到 $2(與 repo 根目錄同樣的相對路徑)。
materialize() {
    sha="$1"
    out="$2"
    src="$work/src-$sha"
    mkdir -p "$src"
    git -C "$src" init --quiet
    git -C "$src" fetch --quiet --depth 1 "$repo" "$sha"
    git -C "$src" checkout --quiet FETCH_HEAD
    (cd "$src" && npm ci --silent --no-audit --no-fund && npm run --silent build:relay >/dev/null)

    version="$(node -e 'process.stdout.write(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).version)' "$src/relay-artifact/manifest.json")"
    if [ -z "$version" ]; then
        echo "$repo@$sha 的 relay-artifact/manifest.json 沒有 version" >&2
        exit 1
    fi
    mkdir -p "$out/$relative_out"
    cp "$src/relay-artifact/index.js" "$out/$relative_out/index.js"
    cp "$src/relay-artifact/manifest.json" "$out/$relative_out/manifest.json"
    {
        echo "# 由 scripts/sync-purrdr-relay.sh 產生，不要手動修改。來源 $repo"
        echo "commit=$sha"
        echo "relay_version=$version"
    } > "$out/$relative_out/VERSION"
}

case "${1:-}" in
    --check)
        if [ ! -f "$version_file" ]; then
            echo "找不到 $relative_out/VERSION;先跑 scripts/sync-purrdr-relay.sh" >&2
            exit 1
        fi
        sha="$(sed -n 's/^commit=//p' "$version_file")"
        if [ -z "$sha" ]; then
            echo "$relative_out/VERSION 沒有 commit=" >&2
            exit 1
        fi
        expected="$work/expected"
        materialize "$sha" "$expected"
        status=0
        for name in index.js manifest.json VERSION; do
            diff -u "$expected/$relative_out/$name" "$root/$relative_out/$name" || status=1
        done
        if [ "$status" -ne 0 ]; then
            echo "與 $repo@$sha 的建置結果不同：中繼檔案不要手改，在 purrdr.server 改好後執行 scripts/sync-purrdr-relay.sh" >&2
            exit 1
        fi
        echo "與 $repo@$sha 一致"
        ;;
    -*)
        echo "用法:scripts/sync-purrdr-relay.sh [ref] | --check" >&2
        exit 2
        ;;
    *)
        ref="${1:-master}"
        sha="$(resolve "$ref")"
        case "$sha" in
            *[!0-9a-f]* | "")
                echo "無法把 $ref 解析成 commit:$sha" >&2
                exit 1
                ;;
        esac
        materialize "$sha" "$root"
        echo "已同步 $repo@$sha(中繼 $(sed -n 's/^relay_version=//p' "$version_file"))"
        ;;
esac
