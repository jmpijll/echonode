#!/bin/bash
# CI helper: make the newest stable Xcode on the runner image the active one
# and check it meets the minimum the README and CONTRIBUTING.md promise.
# Both workflows call this right after checkout.
#
# Picks from /Applications/Xcode_<version>.app (the layout of GitHub's macOS
# images), skips beta and release-candidate bundles, and exports
# DEVELOPER_DIR through $GITHUB_ENV so later steps use it. If no versioned
# bundle qualifies, it falls back to the Xcode that is already selected and
# fails when that one is a beta or release candidate (judged by the resolved
# bundle path) or is too old.
set -euo pipefail

required="${REQUIRED_XCODE:-26.6}"

is_prerelease() {
  case "$1" in *[Bb]eta* | *[Rr]elease_[Cc]andidate* | *_RC*) return 0 ;; *) return 1 ;; esac
}

version_ok() { [ "$(printf '%s\n%s\n' "$required" "$1" | sort -V | head -n1)" = "$required" ]; }

best_app=""
best_version="0"
for app in /Applications/Xcode_[0-9]*.app; do
  [ -d "$app" ] || continue
  is_prerelease "$app" && continue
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
  # xcode-select -p honours DEVELOPER_DIR; follow symlinks such as Xcode.app.
  selected=$(cd "$(xcode-select -p)/../.." && pwd -P)
  if is_prerelease "$selected"; then
    echo "error: the selected Xcode is a pre-release ($selected)." >&2
    exit 1
  fi
  current=$(xcodebuild -version | sed -nE 's/^Xcode ([0-9][0-9.]*).*/\1/p')
  if [ -z "$current" ] || ! version_ok "$current"; then
    echo "error: no installed Xcode is $required or newer (selected: ${current:-unknown})." >&2
    ls -d /Applications/Xcode* >&2 || true
    exit 1
  fi
  echo "Using the already selected Xcode $current ($selected)"
fi

xcodebuild -version
