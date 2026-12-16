#!/bin/bash
# The Sparkle command-line tools the release is written against (ADR 0009), and
# how to get exactly those. The SPM package only carries the framework, so
# `generate_appcast`, `sign_update` and `generate_keys` come from Sparkle's
# release archive on GitHub, which is downloaded, checked against the SHA-256
# below and unpacked into the gitignored .tools/sparkle (like lint-tools.sh).
#
#   scripts/sparkle-tools.sh install [dir]    verify the archive and unpack the tools (default: .tools/sparkle)
#
# The archive is kept in the directory. Every run checks its SHA-256 (a missing
# or mismatched archive is downloaded again) and extracts the tools from it
# afresh, so an executable edited under .tools/ is never reused. The tools end up
# in <dir>/bin.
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

archive_ok() { # file
  [ -f "$1" ] && [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$SPARKLE_SHA256" ]
}

install() {
  local dir=${1:-.tools/sparkle} archive work tool
  archive="$dir/Sparkle-$SPARKLE_VERSION.tar.xz"
  mkdir -p "$dir"
  work=$(mktemp -d)
  # shellcheck disable=SC2064 # expand $work now, it is out of scope when the trap fires
  trap "rm -rf '$work'" EXIT
  if ! archive_ok "$archive"; then
    curl -fsSL --retry 3 -o "$work/sparkle.tar.xz" "$SPARKLE_URL"
    archive_ok "$work/sparkle.tar.xz" \
      || { echo "error: the Sparkle $SPARKLE_VERSION archive does not match its pinned SHA-256." >&2; exit 1; }
    mv "$work/sparkle.tar.xz" "$archive"
  fi
  mkdir "$work/unpacked"
  tar -xJf "$archive" -C "$work/unpacked" "${TOOLS[@]/#/./bin/}"
  rm -rf "${dir:?}/bin"
  mkdir -p "$dir/bin"
  for tool in "${TOOLS[@]}"; do
    cp "$work/unpacked/bin/$tool" "$dir/bin/$tool"
    chmod +x "$dir/bin/$tool"
  done
  echo "Installed Sparkle $SPARKLE_VERSION tools into $dir/bin"
}

case "${1:-}" in
  install) install "${2:-}" ;;
  *) echo "usage: scripts/sparkle-tools.sh install [dir]" >&2; exit 2 ;;
esac
