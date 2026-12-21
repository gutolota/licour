#!/bin/bash
# Usage: package-runtime.sh OUT/licour-runtime-x86_64-1 NEW_DIST_DIR
# SHA256SUMS covers the runtime pair only; regenerate when adding the DMG/notices.
set -euo pipefail
[[ $# == 2 ]] || { echo 'Usage: package-runtime.sh RUNTIME_DIR NEW_DIST_DIR' >&2; exit 2; }
scripts=$(cd "$(dirname "$0")" && pwd)
r=${1%/}
name=$(basename "$r")
[[ $name == licour-runtime-x86_64-1 ]] || { echo "Unexpected runtime directory: $name" >&2; exit 1; }
dist=${2%/}
[[ -n $dist && ! -e $dist && ! -L $dist ]] || { echo 'Specify a new destination' >&2; exit 1; }
src=$name-sources.tar
bash "$scripts/check-runtime.sh" "$r" "$r-sources.tar"
stage=$(mktemp -d "${dist}.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
export COPYFILE_DISABLE=1
cp "$r-sources.tar" "$stage/$src"
tar -czf "$stage/$name.tar.gz" -C "$(dirname "$r")" "$name"
(
  cd "$stage"
  mkdir verify
  tar -xzf "$name.tar.gz" -C verify
  bash "$scripts/check-runtime.sh" "verify/$name" "$src"
  rm -rf verify
  shasum -a 256 "$name.tar.gz" "$src" > SHA256SUMS
  shasum -a 256 -c SHA256SUMS
)
mv "$stage" "$dist"
trap - EXIT
printf 'Runtime packages: %s\n' "$dist"
