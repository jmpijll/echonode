#!/bin/bash
# Build, sign, (optionally) notarize, package, and publish a release DMG
# locally — the same steps .github/workflows/release.yml runs on a tag
# push, for use while that workflow is paused (docs/HANDOFF.md tracks why
# and how to re-enable it; `gh workflow enable Release` flips it back).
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
# release.yml's own ad-hoc fallback path already used. See docs/SIGNING.md
# ("Local release notarization") for how to create a profile — that's a
# one-time step you run yourself, never something to hand an agent.
set -euo pipefail

REPO="jmpijll/echonode"

VERSION="${1:?Usage: scripts/release-local.sh <version, e.g. 1.9.0>}"
VERSION="${VERSION#v}"
TAG="v$VERSION"

cd "$(dirname "$0")/.."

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

PROJECT_VERSION=$(python3 -I - <<'PY'
import re

def parse_scalar(raw: str) -> str:
    s = raw.strip()
    if not s:
        raise ValueError("empty MARKETING_VERSION")
    if s[0] in ("'", '"'):
        q = s[0]
        m = re.fullmatch(rf'{q}([^{q}]*){q}(?:\s+#.*)?', s)
        if not m:
            raise ValueError(f"invalid quoted MARKETING_VERSION: {s!r}")
        val = m.group(1)
    else:
        val = re.sub(r'\s+#.*$', '', s).strip()
        if any(c.isspace() for c in val) or '#' in val:
            raise ValueError(f"unexpected trailing tokens in MARKETING_VERSION: {s!r}")
    if not val or any(c.isspace() for c in val):
        raise ValueError(f"invalid MARKETING_VERSION scalar: {val!r}")
    return val

with open("project.yml", encoding="utf-8") as f:
    lines = f.readlines()

in_settings = False
settings_indent = -1
settings_child_indent = None
in_base = False
base_indent = -1
base_child_indent = None
found = None

for lineno, line in enumerate(lines, 1):
    stripped = line.lstrip(" \t")
    if not stripped or stripped.startswith("#") or stripped in ("\n", "\r\n"):
        continue
    indent = len(line) - len(stripped)
    if "\t" in line[:indent]:
        raise ValueError(f"tab indentation on line {lineno}")
    body = stripped.rstrip("\r\n")

    if in_base and indent <= base_indent:
        in_base = False
        base_child_indent = None
    if in_settings and indent <= settings_indent:
        in_settings = False
        settings_child_indent = None

    if not in_settings:
        if indent == 0 and re.fullmatch(r'settings\s*:(?:\s+#.*)?', body):
            in_settings = True
            settings_indent = indent
        continue

    if settings_child_indent is None:
        settings_child_indent = indent
    if not in_base:
        if indent == settings_child_indent and re.fullmatch(r'base\s*:(?:\s+#.*)?', body):
            in_base = True
            base_indent = indent
        continue

    if base_child_indent is None:
        base_child_indent = indent
    if indent == base_child_indent:
        m = re.match(r'^MARKETING_VERSION\s*:(.*)$', body)
        if m:
            if found is not None:
                raise ValueError("duplicate settings.base.MARKETING_VERSION")
            found = parse_scalar(m.group(1))

if found is None:
    raise ValueError("missing settings.base.MARKETING_VERSION")
print(found)
PY
)
if [ "$PROJECT_VERSION" != "$VERSION" ]; then
  echo "error: project.yml MARKETING_VERSION ($PROJECT_VERSION) does not match requested version ($VERSION)." >&2
  exit 1
fi

echo "==> Generating Xcode project"
scripts/generate-project.sh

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
rm -f "$DMG"
create-dmg \
  --volname "EchoNode $VERSION" \
  --window-size 500 320 \
  --icon-size 100 \
  --icon "EchoNode.app" 140 150 \
  --app-drop-link 360 150 \
  "$DMG" \
  "build/export" || true
# create-dmg can exit non-zero on a benign Finder AppleScript race even
# after writing the DMG successfully — the file's existence is the real
# check (same note as release.yml).
test -f "$DMG"

echo "==> Extracting release notes from CHANGELOG.md"
NOTES=$(awk -v ver="## [$VERSION]" '
  $0 ~ /^## \[/ { if (found) exit; if (index($0, ver) == 1) { found=1; next } }
  found { print }
' CHANGELOG.md)
if [ -z "$NOTES" ]; then
  NOTES="See [CHANGELOG.md](https://github.com/$REPO/blob/main/CHANGELOG.md) for details."
fi
if [ "$NOTARIZED" != "true" ]; then
  GATEKEEPER_NOTE='⚠️ **This build is not notarized** (built locally without a notarytool profile). macOS Gatekeeper will show an "unidentified developer" warning on first launch — right-click the app → Open, or run `xattr -d com.apple.quarantine /Applications/EchoNode.app`.'
  NOTES=$(printf '%s\n\n%s' "$NOTES" "$GATEKEEPER_NOTE")
fi
echo "$NOTES" > release_notes.md

echo "==> Publishing GitHub Release"
gh release create "$TAG" "$DMG" \
  --repo "$REPO" \
  --title "EchoNode $VERSION" \
  --notes-file release_notes.md

rm -f release_notes.md
echo "==> Done: $TAG released with $DMG (notarized: $NOTARIZED)"
