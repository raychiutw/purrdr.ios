#!/usr/bin/env bash
# PROTOTYPE(#767,可丟):下載固定版本的候選套件到 .libs/,不進 git。
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
libs="$here/.libs"
mkdir -p "$libs"
cd "$libs"
for spec in pele@1.13.0 @highlightjs/cdn-assets@11.12.0 prismjs@1.30.0 katex@0.19.1 temml@0.14.0; do
  name="${spec%@*}"; name="${name//\//-}"; name="${name#@}"
  rm -rf "$name" && mkdir -p "$name"
  tarball="$(npm pack "$spec" --silent | tail -1)"
  tar xzf "$tarball" -C "$name" --strip-components=1
  rm -f "$tarball"
done
ls "$libs"
