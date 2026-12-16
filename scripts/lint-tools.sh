#!/bin/bash
# The SwiftLint and SwiftFormat versions `make lint` is written against, and
# how to get exactly those. CI installs them with `install`; `make lint` runs
# `check`, so a different version fails with a clear message instead of
# reporting different findings than CI does. Homebrew can't pin versions,
# which is why the official release binaries are downloaded and verified here.
#
#   scripts/lint-tools.sh check            fail unless both tools are the required version
#   scripts/lint-tools.sh install [dir]    download both into dir (default: .tools/bin in the
#                                          repo, which `make` puts first on PATH) and verify SHA-256
#
# To bump a version: change it and its SHA-256 below (the release asset's
# digest on GitHub), run `scripts/lint-tools.sh install`, fix new findings.
set -euo pipefail
cd "$(dirname "$0")/.."

SWIFTLINT_VERSION=0.65.0
SWIFTLINT_URL="https://github.com/realm/SwiftLint/releases/download/$SWIFTLINT_VERSION/portable_swiftlint.zip"
SWIFTLINT_SHA256=d6cb0aa7a2f5f1ef306fc9e37bcb54dc9a26facc8f7784ac0c3dd3eccf5c6ba6

SWIFTFORMAT_VERSION=0.62.1
SWIFTFORMAT_URL="https://github.com/nicklockwood/SwiftFormat/releases/download/$SWIFTFORMAT_VERSION/swiftformat.zip"
SWIFTFORMAT_SHA256=7cb1cb1fae04932047c7015441c543848e8e60e1572d808d080e0a1f1661114a

# Same PATH rule as the Makefile, so `check` sees what `make lint` will run.
PATH="$PWD/.tools/bin:$PATH"

check() {
  local ok=0 found
  found=$(swiftlint version 2>/dev/null || true)
  if [ "$found" != "$SWIFTLINT_VERSION" ]; then
    echo "error: SwiftLint ${found:-not found}, but $SWIFTLINT_VERSION is required." >&2
    ok=1
  fi
  found=$(swiftformat --version 2>/dev/null || true)
  if [ "$found" != "$SWIFTFORMAT_VERSION" ]; then
    echo "error: SwiftFormat ${found:-not found}, but $SWIFTFORMAT_VERSION is required." >&2
    ok=1
  fi
  if [ "$ok" -ne 0 ]; then
    echo "Run scripts/lint-tools.sh install (installs into .tools/bin, which make uses first)." >&2
  fi
  return "$ok"
}

fetch() { # name url sha256 dir
  local name=$1 url=$2 sha=$3 dir=$4 work
  work=$(mktemp -d)
  curl -fsSL --retry 3 -o "$work/$name.zip" "$url"
  echo "$sha  $work/$name.zip" | shasum -a 256 -c - > /dev/null
  unzip -q -o "$work/$name.zip" "$name" -d "$dir"
  chmod +x "$dir/$name"
  rm -rf "$work"
}

install() {
  local dir=${1:-.tools/bin}
  mkdir -p "$dir"
  fetch swiftlint "$SWIFTLINT_URL" "$SWIFTLINT_SHA256" "$dir"
  fetch swiftformat "$SWIFTFORMAT_URL" "$SWIFTFORMAT_SHA256" "$dir"
  echo "Installed SwiftLint $SWIFTLINT_VERSION and SwiftFormat $SWIFTFORMAT_VERSION into $dir"
}

case "${1:-}" in
  check) check ;;
  install) install "${2:-}" ;;
  *) echo "usage: scripts/lint-tools.sh check | install [dir]" >&2; exit 2 ;;
esac
