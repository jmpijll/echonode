#!/bin/bash
# The Sparkle command-line tools the release is written against (ADR 0009), and
# how to get exactly those. The SPM package only carries the framework, so
# `generate_appcast`, `sign_update` and `generate_keys` come from Sparkle's
# release archive on GitHub, which is downloaded, checked against the SHA-256
# below and unpacked into the gitignored .tools/sparkle (like lint-tools.sh).
#
#   scripts/sparkle-tools.sh install [dir]    download, verify and unpack (default: .tools/sparkle)
#   scripts/sparkle-tools.sh path [dir]       print the bin directory, failing if the tools are not installed
#
# SPARKLE_VERSION must equal the Sparkle exactVersion in project.yml, so a
# framework bump cannot leave the tools behind; scripts/check_dependency_pins.py
# (part of `make lint`) enforces it, and reads the two assignments below.
# To bump: change both, set SPARKLE_SHA256 to the asset's digest on the GitHub
# release page, and run `install`.
set -euo pipefail
cd "$(dirname "$0")/.."

SPARKLE_VERSION=2.11.0
SPARKLE_SHA256=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
SPARKLE_URL="https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
TOOLS=(generate_appcast sign_update generate_keys)

stamp="$SPARKLE_VERSION $SPARKLE_SHA256"

installed() { # dir
  [ "$(cat "$1/.pin" 2> /dev/null || true)" = "$stamp" ] || return 1
  local tool
  for tool in "${TOOLS[@]}"; do
    [ -x "$1/bin/$tool" ] || return 1
  done
}

install() {
  local dir=${1:-.tools/sparkle} work
  if installed "$dir"; then
    echo "Sparkle $SPARKLE_VERSION tools already installed in $dir"
    return 0
  fi
  work=$(mktemp -d)
  # shellcheck disable=SC2064 # expand $work now, it is out of scope when the trap fires
  trap "rm -rf '$work'" EXIT
  curl -fsSL --retry 3 -o "$work/sparkle.tar.xz" "$SPARKLE_URL"
  echo "$SPARKLE_SHA256  $work/sparkle.tar.xz" | shasum -a 256 -c - > /dev/null \
    || { echo "error: the Sparkle $SPARKLE_VERSION archive does not match its pinned SHA-256." >&2; exit 1; }
  mkdir "$work/unpacked"
  tar -xJf "$work/sparkle.tar.xz" -C "$work/unpacked" "${TOOLS[@]/#/./bin/}"
  rm -rf "$dir"
  mkdir -p "$dir/bin"
  local tool
  for tool in "${TOOLS[@]}"; do
    cp "$work/unpacked/bin/$tool" "$dir/bin/$tool"
    chmod +x "$dir/bin/$tool"
  done
  echo "$stamp" > "$dir/.pin"
  echo "Installed Sparkle $SPARKLE_VERSION tools into $dir/bin"
}

path() {
  local dir=${1:-.tools/sparkle}
  installed "$dir" || { echo "error: Sparkle $SPARKLE_VERSION tools are not installed in $dir. Run scripts/sparkle-tools.sh install." >&2; exit 1; }
  echo "$(cd "$dir/bin" && pwd)"
}

case "${1:-}" in
  install) install "${2:-}" ;;
  path) path "${2:-}" ;;
  *) echo "usage: scripts/sparkle-tools.sh install | path [dir]" >&2; exit 2 ;;
esac
