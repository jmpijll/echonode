#!/bin/bash
# Build, sign, (optionally) notarize, package, and publish a release DMG
# on this Mac — the same steps .github/workflows/release.yml runs on a tag
# push. Use this script or the workflow for a given tag, never both: they
# both create the GitHub Release, and the second one fails. Pushing the tag
# starts the workflow, so run `gh workflow disable Release` BEFORE pushing the
# tag (disabling afterwards cannot stop a run that already started), and
# `gh workflow enable Release` after this script, also if it fails.
#
# Usage: scripts/release-local.sh <version>   e.g. scripts/release-local.sh 1.9.0
#
# Requires the vX.Y.Z tag to already exist and be pushed:
#   git tag -a vX.Y.Z -m '...' && git push origin vX.Y.Z
# This script does not create or push tags — tagging is a release decision,
# not a packaging step.
#
# Notarization is optional and env-gated, exactly like release.yml's own
# signing-mode detection: set NOTARY_PROFILE to a `xcrun notarytool
# store-credentials` keychain-profile name to notarize+staple. Without it,
# the DMG is still Developer-ID-signed (ADR 0008's project.yml default) but
# not notarized, and the release notes get the same Gatekeeper caveat
# release.yml's own ad-hoc fallback path uses. See docs/SIGNING.md
# ("Local release notarization") for how to create a profile — that's a
# one-time step you run yourself, never something to hand an agent.
#
# Sparkle (ADR 0009): the app's nested Sparkle helpers are signed with the same
# identity before notarizing, and the release carries a signed appcast.xml next
# to the DMG. The appcast is signed with the EdDSA key in the login Keychain
# (created once with the pinned `generate_keys`, docs/SIGNING.md), which the
# script looks for before it builds anything. It is verified against the public
# key inside the built app before the release is published.
set -euo pipefail

REPO="jmpijll/echonode"

VERSION="${1:?Usage: scripts/release-local.sh <version, e.g. 1.9.0>}"
VERSION="${VERSION#v}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: invalid version ($VERSION). Expected X.Y.Z (e.g. 4.3.1)." >&2
  exit 1
fi
TAG="v$VERSION"

cd "$(dirname "$0")/.."

NOTES_FILE="release_notes.md"
APPCAST="dist/appcast.xml"
# Artifacts are disposable until they are verified. Once the DMG and the app
# bundle have passed their checks, a later failure (e.g. the upload's network or
# auth) keeps them so you can finish the upload manually (gh release create)
# without rebuilding or re-notarizing.
KEEP_ARTIFACTS_ON_ERROR=0
cleanup() {
  local status=$?
  trap - EXIT
  rm -f "$NOTES_FILE" build/export/EchoNode.zip
  if [ "$status" -ne 0 ]; then
    if [ "$KEEP_ARTIFACTS_ON_ERROR" -eq 1 ]; then
      echo "error: release-local exited $status; keeping the verified artifacts ($DMG, build/)." >&2
    else
      rm -rf build
      if [ -n "${DMG:-}" ]; then
        rm -f "$DMG"
      fi
      rm -f "$APPCAST"
      echo "error: release-local exited $status; temporary build artifacts were removed." >&2
    fi
  fi
  exit "$status"
}
trap cleanup EXIT

STATUS="$(git status --porcelain --untracked-files=normal)"
if [ -n "$STATUS" ]; then
  echo "error: git working tree is not clean. Commit or stash changes before releasing." >&2
  exit 1
fi

if ! TAG_COMMIT=$(git rev-parse --verify --quiet "refs/tags/$TAG^{commit}"); then
  echo "error: tag $TAG does not exist locally. Create and push it first:" >&2
  echo "  git tag -a $TAG -m '...' && git push origin $TAG" >&2
  exit 1
fi

HEAD_COMMIT=$(git rev-parse HEAD)
if [ "$HEAD_COMMIT" != "$TAG_COMMIT" ]; then
  echo "error: HEAD ($HEAD_COMMIT) does not match $TAG ($TAG_COMMIT). Check out $TAG before releasing." >&2
  exit 1
fi

SPEC_JSON="$(xcodegen dump --spec project.yml --type json)"
PROJECT_VERSION="$(printf '%s' "$SPEC_JSON" | python3 -I -c '
import json, re, sys

semver = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
spec = json.load(sys.stdin)
settings = spec.get("settings") or {}
target_settings = (spec.get("targets") or {}).get("EchoNode", {}).get("settings") or {}

layers = [
    ("settings.base", settings.get("base") or {}),
    ("settings.configs.Release", (settings.get("configs") or {}).get("Release") or {}),
    ("targets.EchoNode.settings.base", target_settings.get("base") or {}),
    ("targets.EchoNode.settings.configs.Release", (target_settings.get("configs") or {}).get("Release") or {}),
]

resolved = None
seen = []
for name, layer in layers:
    if "MARKETING_VERSION" in layer:
        val = layer["MARKETING_VERSION"]
        if not isinstance(val, str) or not semver.fullmatch(val):
            raise SystemExit(f"error: invalid MARKETING_VERSION in {name}: {val!r} (expected X.Y.Z)")
        seen.append((name, val))
        resolved = val

if resolved is None:
    raise SystemExit("error: missing MARKETING_VERSION in project.yml")

for name, val in seen:
    if val != resolved:
        raise SystemExit(f"error: conflicting MARKETING_VERSION in {name} ({val}) vs resolved Release value ({resolved})")

print(resolved)
')"
if [ "$PROJECT_VERSION" != "$VERSION" ]; then
  echo "error: project.yml MARKETING_VERSION ($PROJECT_VERSION) does not match requested version ($VERSION)." >&2
  exit 1
fi

echo "==> Generating Xcode project"
scripts/generate-project.sh

echo "==> Checking the Sparkle public key"
scripts/check-sparkle-key.sh

echo "==> Installing the pinned Sparkle tools"
scripts/sparkle-tools.sh install
SPARKLE_BIN="$(scripts/sparkle-tools.sh path)"

# `generate_keys -p` only prints the public half of the Keychain item. Never run
# `generate_keys` without -p here: it would create a key when none exists.
echo "==> Checking the Sparkle signing key in the login Keychain"
if ! KEYCHAIN_PUBLIC_KEY="$("$SPARKLE_BIN/generate_keys" -p 2>&1)"; then
  echo "error: no Sparkle signing key in the login Keychain ($KEYCHAIN_PUBLIC_KEY)." >&2
  echo "       Create one once, yourself, with: $SPARKLE_BIN/generate_keys (docs/SIGNING.md)." >&2
  exit 1
fi
PROJECT_PUBLIC_KEY="$(xcodebuild -project EchoNode.xcodeproj -scheme EchoNode -configuration Release -showBuildSettings 2>/dev/null |
  sed -nE 's/^ *SPARKLE_PUBLIC_ED_KEY = (.*)$/\1/p' | sort -u)"
if [ "$KEYCHAIN_PUBLIC_KEY" != "$PROJECT_PUBLIC_KEY" ]; then
  echo "error: the Keychain's Sparkle key ($KEYCHAIN_PUBLIC_KEY) is not SPARKLE_PUBLIC_ED_KEY in project.yml ($PROJECT_PUBLIC_KEY)." >&2
  echo "       The app would reject every update signed with it." >&2
  exit 1
fi

echo "==> Building archive (Release configuration, Developer ID signing)"
rm -rf build
xcodebuild archive \
  -project EchoNode.xcodeproj -scheme EchoNode -configuration Release \
  -archivePath build/EchoNode.xcarchive \
  -destination 'platform=macOS,arch=arm64' \
  -quiet

echo "==> Exporting app from archive"
mkdir -p build/export
cp -R build/EchoNode.xcarchive/Products/Applications/EchoNode.app build/export/

# Xcode leaves Sparkle's helpers ad-hoc signed, which notarization rejects. Use the
# identity the app was just signed with, so the helpers cannot get another one.
echo "==> Signing Sparkle's helpers"
SIGNATURE_INFO="$(codesign -dvv build/export/EchoNode.app 2>&1)"
IDENTITY="$(sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p' <<< "$SIGNATURE_INFO" | head -n 1)"
if [ -z "$IDENTITY" ]; then
  echo "error: build/export/EchoNode.app is not signed with a Developer ID Application identity." >&2
  exit 1
fi
scripts/sign-sparkle.sh build/export/EchoNode.app "$IDENTITY"

NOTARIZED=false
if [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "==> Notarizing and stapling (keychain profile: $NOTARY_PROFILE)"
  ditto -c -k --keepParent build/export/EchoNode.app build/export/EchoNode.zip
  xcrun notarytool submit build/export/EchoNode.zip --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple build/export/EchoNode.app
  rm build/export/EchoNode.zip
  NOTARIZED=true
else
  echo "==> Skipping notarization (NOTARY_PROFILE not set — see docs/SIGNING.md)"
fi

echo "==> Creating DMG"
mkdir -p dist
DMG="dist/EchoNode-$VERSION.dmg"
scripts/make-dmg.sh build/export/EchoNode.app "$VERSION" "$DMG"

# Never publish an artifact that was not verified: the DMG image itself, the
# app bundle it was built from, and the version that bundle reports.
echo "==> Verifying the DMG and the packaged app"
if ! hdiutil verify "$DMG" > /dev/null; then
  echo "error: DMG failed hdiutil verify: $DMG" >&2
  exit 1
fi
APP="build/export/EchoNode.app"
if ! codesign --verify --deep --strict "$APP"; then
  echo "error: packaged app failed codesign verification: $APP" >&2
  exit 1
fi
BUNDLE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [ "$BUNDLE_VERSION" != "$VERSION" ]; then
  echo "error: packaged app is version '$BUNDLE_VERSION', expected $VERSION." >&2
  exit 1
fi
# Past this point the DMG, its signature and its version are all verified, so a
# publishing failure keeps them for a retry instead of deleting the work.
KEEP_ARTIFACTS_ON_ERROR=1

echo "==> Extracting release notes from CHANGELOG.md"
NOTES=$(awk -v ver="## [$VERSION]" '
  $0 ~ /^## \[/ { if (found) exit; if (index($0, ver) == 1) { found=1; next } }
  found { print }
' CHANGELOG.md)
if [ -z "$NOTES" ]; then
  NOTES="See [CHANGELOG.md](https://github.com/$REPO/blob/main/CHANGELOG.md) for details."
fi
# The appcast shows these notes in the update window, without the Gatekeeper caveat below.
printf '%s\n' "$NOTES" > build/changelog-notes.md
if [ "$NOTARIZED" != "true" ]; then
  echo "warning: this build is not notarized, and the appcast will offer it to every installed copy." >&2
  GATEKEEPER_NOTE='⚠️ **This build is not notarized** (built locally without a notarytool profile). macOS Gatekeeper will show an "unidentified developer" warning on first launch — right-click the app → Open, or run `xattr -d com.apple.quarantine /Applications/EchoNode.app`.'
  NOTES=$(printf '%s\n\n%s' "$NOTES" "$GATEKEEPER_NOTE")
fi
echo "$NOTES" > "$NOTES_FILE"

echo "==> Generating the signed appcast"
scripts/make-appcast.sh "$VERSION" "$APP" "$DMG" build/changelog-notes.md "$APPCAST"

echo "==> Publishing GitHub Release"
GH_REPO="$REPO" scripts/publish-release.sh "$TAG" "EchoNode $VERSION" "$NOTES_FILE" "$DMG" "$APPCAST"

echo "==> Done: $TAG released with $DMG and $APPCAST (notarized: $NOTARIZED)"
