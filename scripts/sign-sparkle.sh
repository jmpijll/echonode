#!/bin/bash
# Signs the Sparkle code inside a built EchoNode.app for distribution (ADR 0009).
#
#   scripts/sign-sparkle.sh <EchoNode.app> <signing identity> [verify-only]
#
# Xcode embeds Sparkle.framework straight from the package and re-signs only the
# framework itself, so Sparkle's own helpers (Autoupdate, Updater.app) stay
# ad-hoc signed, which notarization rejects. Run this on the app taken out of
# `xcodebuild archive`, before notarizing. It
#
#  1. removes Sparkle's XPC services: they exist for sandboxed apps, and EchoNode
#     is not sandboxed and enables none of them (no SUEnable*Service key);
#  2. signs Autoupdate, Updater.app and the framework with the identity, hardened
#     runtime and a secure timestamp, using Sparkle's documented commands and no
#     --deep (https://sparkle-project.org/documentation/sandboxing/);
#  3. signs the app again, keeping its entitlements, requirements and flags, as
#     its seal covers the changed framework;
#  4. verifies the result: every Sparkle binary and the app carry the same team,
#     and `codesign --verify --deep --strict` passes. With a real identity the
#     team must be a real one, so a fully ad-hoc app fails.
#
# "verify-only" skips 1 to 3. Pass identity "-" for an ad-hoc signature (no
# timestamp); only then is a team-less app accepted.
set -euo pipefail

app="${1:?usage: sign-sparkle.sh <EchoNode.app> <signing identity> [verify-only]}"
identity="${2:?usage: sign-sparkle.sh <EchoNode.app> <signing identity> [verify-only]}"
mode="${3:-sign}"
framework="${app}/Contents/Frameworks/Sparkle.framework"
version="${framework}/Versions/B"
[ -d "$version" ] || { echo "error: ${version} not found" >&2; exit 1; }

if [ "$mode" != "verify-only" ]; then
  timestamp="--timestamp"
  [ "$identity" = "-" ] && timestamp="--timestamp=none"
  rm -rf "${version}/XPCServices" "${framework}/XPCServices"
  for item in "${version}/Autoupdate" "${version}/Updater.app" "${framework}"; do
    codesign --force --sign "$identity" --options runtime "$timestamp" "$item"
  done
  codesign --force --sign "$identity" "$timestamp" --preserve-metadata=identifier,entitlements,requirements,flags "$app"
fi

team() {
  codesign -dvv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'
}
expected="$(team "$app")"
# A real identity must give a real team. A fully ad-hoc app reports 'not set'
# for itself and every helper, which would otherwise compare as equal.
if [ "$identity" != "-" ] && { [ -z "$expected" ] || [ "$expected" = "not set" ]; }; then
  echo "error: the app has no signing team, but a signing identity was given; it is not signed for distribution" >&2
  exit 1
fi
for item in "${version}/Autoupdate" "${version}/Updater.app" "${framework}"; do
  actual="$(team "$item")"
  if [ "$actual" != "$expected" ]; then
    echo "error: ${item#"$app"/} has team '${actual}', the app has '${expected}'" >&2
    exit 1
  fi
done
if [ -e "${version}/XPCServices" ]; then
  echo "error: Sparkle's XPC services are still in the app" >&2
  exit 1
fi
codesign --verify --deep --strict "$app"
echo "Sparkle signing verified for ${app} (team '${expected:-none}')"
