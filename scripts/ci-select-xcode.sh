#!/bin/bash
# CI helper: make the newest stable Xcode on the runner image the active one
# and check it meets the minimum the README and CONTRIBUTING.md promise.
# Both workflows call this right after checkout.
#
# Picks from /Applications/Xcode_<version>.app (the layout of GitHub's macOS
# images), skips beta and release-candidate bundles, and exports
# DEVELOPER_DIR through $GITHUB_ENV so later steps use it. If no versioned
# bundle qualifies, it falls back to whatever Xcode is already selected and
# fails when that one is too old.
set -euo pipefail

required="${REQUIRED_XCODE:-26.6}"

version_ok() { [ "$(printf '%s\n%s\n' "$required" "$1" | sort -V | head -n1)" = "$required" ]; }

best_app=""
best_version="0"
for app in /Applications/Xcode_[0-9]*.app; do
  [ -d "$app" ] || continue
  case "$app" in *[Bb]eta* | *[Rr]elease_[Cc]andidate* | *_RC*) continue ;; esac
  version=$(defaults read "$app/Contents/Info" CFBundleShortVersionString 2>/dev/null || true)
  [ -n "$version" ] || continue
  if version_ok "$version" && [ "$(printf '%s\n%s\n' "$best_version" "$version" | sort -V | tail -n1)" = "$version" ]; then
    best_app="$app"
    best_version="$version"
  fi
done

if [ -n "$best_app" ]; then
  echo "Using $best_app (Xcode $best_version)"
  export DEVELOPER_DIR="$best_app/Contents/Developer"
  if [ -n "${GITHUB_ENV:-}" ]; then
    echo "DEVELOPER_DIR=$DEVELOPER_DIR" >> "$GITHUB_ENV"
  fi
else
  current=$(xcodebuild -version | sed -nE 's/^Xcode ([0-9][0-9.]*).*/\1/p')
  if [ -z "$current" ] || ! version_ok "$current"; then
    echo "error: no installed Xcode is $required or newer (selected: ${current:-unknown})." >&2
    ls -d /Applications/Xcode* >&2 || true
    exit 1
  fi
  echo "Using the already selected Xcode $current"
fi

xcodebuild -version
