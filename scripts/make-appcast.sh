#!/bin/bash
# Generates the release's signed appcast.xml and refuses to hand it back unless
# scripts/verify-appcast.swift accepts it (ADR 0009).
#
#   scripts/make-appcast.sh <X.Y.Z> <EchoNode.app> <EchoNode-X.Y.Z.dmg> <release-notes.md> <appcast.xml>
#
# The app is the one inside the DMG (generate_appcast reads its version, minimum
# system and Sparkle keys from the DMG itself, and signs the feed because the app
# sets SURequireSignedFeed; the verifier reads the same keys from this app).
# generate_appcast runs in a fresh folder holding only the new DMG and its notes
# (EchoNode-X.Y.Z.md, embedded in the feed), so the feed has exactly one item:
# Sparkle only ever needs the newest. generate_appcast signs the DMG and the feed
# and adds `sparkle:bundleIdentifier` under <channel>, so the XML is never edited by hand.
#
# The EdDSA private key comes from one of two places:
#  - CI: the SPARKLE_ED_PRIVATE_KEY environment variable (the Actions secret). It is
#    piped to generate_appcast's stdin (`--ed-key-file -`), never written to a file or
#    put in a command line, and unset before any other command runs;
#  - on a Mac: the login Keychain item under the account `echonode`. Sparkle's default
#    account is not used, because it can hold another app's key.
set -euo pipefail
# Take the key out of the environment at once, so no other command inherits it.
ED_KEY="${SPARKLE_ED_PRIVATE_KEY:-}"
unset SPARKLE_ED_PRIVATE_KEY

VERSION="${1:?usage: make-appcast.sh <X.Y.Z> <EchoNode.app> <EchoNode-X.Y.Z.dmg> <release-notes.md> <appcast.xml>}"
APP="${2:?missing the app}"
DMG="${3:?missing the DMG}"
NOTES="${4:?missing the release notes}"
OUT="${5:?missing the output path}"

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: invalid version '$VERSION'." >&2; exit 1; }
[ -d "$APP" ] || { echo "error: app not found: $APP" >&2; exit 1; }
[ -f "$DMG" ] || { echo "error: DMG not found: $DMG" >&2; exit 1; }
[ -s "$NOTES" ] || { echo "error: release notes missing or empty: $NOTES" >&2; exit 1; }
[ "$(basename "$DMG")" = "EchoNode-$VERSION.dmg" ] || { echo "error: the DMG must be named EchoNode-$VERSION.dmg." >&2; exit 1; }

# Absolute paths, resolved from the caller's directory before moving to the repo root.
DMG="$(cd "$(dirname "$DMG")" && pwd)/$(basename "$DMG")"
NOTES="$(cd "$(dirname "$NOTES")" && pwd)/$(basename "$NOTES")"
APP="$(cd "$APP" && pwd)"
mkdir -p "$(dirname "$OUT")"
OUT="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"

cd "$(dirname "$0")/.."
scripts/sparkle-tools.sh install > /dev/null
TOOLS="$PWD/.tools/sparkle/bin"
VERIFIER="$PWD/scripts/verify-appcast.swift"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/archives"
cp -p "$DMG" "$WORK/archives/"
cp "$NOTES" "$WORK/archives/EchoNode-$VERSION.md"
rm -f "$OUT"

echo "==> Generating the appcast for $VERSION"
generate=("$TOOLS/generate_appcast"
  --download-url-prefix "https://github.com/jmpijll/echonode/releases/download/v$VERSION/"
  --embed-release-notes
  -o "$WORK/appcast.xml")
# A relative "-" is a file name to generate_appcast when one exists in the directory.
cd "$WORK"
if [ -n "$ED_KEY" ]; then
  printf '%s\n' "$ED_KEY" | "${generate[@]}" --ed-key-file - archives
else
  "${generate[@]}" --account echonode archives
fi

echo "==> Verifying the appcast against the app's public key"
[ -s "$WORK/appcast.xml" ] || { echo "error: generate_appcast wrote no appcast." >&2; exit 1; }
"$VERIFIER" "$WORK/appcast.xml" "$DMG" "$APP" "$VERSION"
cp "$WORK/appcast.xml" "$OUT"
echo "Appcast written to $OUT"
