#!/bin/bash
# CI helper: make the newest stable Xcode on the runner image the active one
# and check it meets the minimum the README and CONTRIBUTING.md promise.
# Both workflows call this right after checkout.
#
# Picks from /Applications/Xcode_<version>.app (the layout of GitHub's macOS
# images), skips beta and release-candidate bundles, and exports
# DEVELOPER_DIR through $GITHUB_ENV so later steps use it. Each candidate is
# judged by its resolved path, because runner images have shipped versioned
# names such as Xcode_26.6.app as symlinks to a release candidate. If no
# versioned bundle qualifies, it falls back to the Xcode that is already
# selected and fails when that one is a beta or release candidate or is too
# old.
#
#   scripts/ci-select-xcode.sh               select an Xcode (CI)
#   scripts/ci-select-xcode.sh --self-test   check the selection rules on fixtures
set -euo pipefail

required="${REQUIRED_XCODE:-27.0}"

is_prerelease() {
  case "$1" in *[Bb]eta* | *[Rr]elease_[Cc]andidate* | *_RC*) return 0 ;; *) return 1 ;; esac
}

version_ok() { [ "$(printf '%s\n%s\n' "$required" "$1" | sort -V | head -n1)" = "$required" ]; }

# Prints "<resolved app path> <version>" for the newest stable Xcode in $1
# that meets $required, or nothing.
pick_best() {
  local apps_dir="$1" best_app="" best_version="0" app resolved version
  for app in "$apps_dir"/Xcode_[0-9]*.app; do
    [ -d "$app" ] || continue
    resolved=$(cd "$app" && pwd -P)
    { is_prerelease "$app" || is_prerelease "$resolved"; } && continue
    version=$(defaults read "$resolved/Contents/Info" CFBundleShortVersionString 2>/dev/null || true)
    [ -n "$version" ] || continue
    if version_ok "$version" && [ "$(printf '%s\n%s\n' "$best_version" "$version" | sort -V | tail -n1)" = "$version" ]; then
      best_app="$resolved"
      best_version="$version"
    fi
  done
  [ -z "$best_app" ] || echo "$best_app $best_version"
}

self_test() {
  local dir result
  dir=$(mktemp -d)
  trap 'rm -rf "$dir"' RETURN
  fixture() { mkdir -p "$dir/$1/Contents" && defaults write "$dir/$1/Contents/Info" CFBundleShortVersionString "$2"; }
  fixture Xcode_26.5.app 26.5
  fixture Xcode_26.6_Release_Candidate_2.app 26.6
  ln -s "$dir/Xcode_26.6_Release_Candidate_2.app" "$dir/Xcode_26.6.app"
  fixture Xcode_26.7_beta.app 26.7
  required=26.5
  result=$(pick_best "$dir")
  [ "$result" = "$(cd "$dir/Xcode_26.5.app" && pwd -P) 26.5" ] || {
    echo "self-test failed: expected stable 26.5, got '$result'" >&2
    return 1
  }
  required=26.6
  result=$(pick_best "$dir")
  [ -z "$result" ] || {
    echo "self-test failed: expected no stable 26.6+, got '$result'" >&2
    return 1
  }
  fixture Xcode_26.8.app 26.8
  result=$(pick_best "$dir")
  [ "$result" = "$(cd "$dir/Xcode_26.8.app" && pwd -P) 26.8" ] || {
    echo "self-test failed: expected stable 26.8, got '$result'" >&2
    return 1
  }
  echo "ci-select-xcode self-test passed (symlinked release candidate, beta, version floor)"
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
  exit
fi

best=$(pick_best /Applications)
if [ -n "$best" ]; then
  best_app="${best% *}"
  best_version="${best##* }"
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
