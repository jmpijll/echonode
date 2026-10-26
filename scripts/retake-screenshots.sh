#!/bin/bash
# Regenerate the README's Settings screenshots (docs/images/settings-*.png)
# from the Debug build, with sample data and no access to real app state.
#
# Usage: scripts/retake-screenshots.sh [output-dir]     (default: docs/images)
#
# The Debug app takes -EchoNodeScreenshots <dir> (EchoNode/App/ScreenshotRun.swift):
# it skips the real startup, shows fixture data, writes each pane's PNG and quits.
# The run writes to its own UserDefaults domain, so this script runs a COPY of the
# app under a throwaway bundle ID (ad-hoc signed) and deletes that domain after;
# the installed app's defaults, store and permissions are never touched. The app
# refuses -EchoNodeScreenshots under the real bundle ID.
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="$(cd "${1:-docs/images}" 2>/dev/null && pwd || (mkdir -p "${1:-docs/images}" && cd "${1:-docs/images}" && pwd))"
REAL_ID="com.jmpijll.EchoNode"
RUN_ID="$REAL_ID.screenshots"

[ -n "${SKIP_BUILD:-}" ] || make generate build >/dev/null
# Stale images must not pass the check at the end if the run dies early.
rm -f "$OUT"/settings-*.png "$OUT/menu-bar.png" "$OUT/ERROR.txt"
PRODUCTS="$(xcodebuild -project EchoNode.xcodeproj -scheme EchoNode -destination 'platform=macOS,arch=arm64' \
    -showBuildSettings 2>/dev/null | awk '/^ *BUILT_PRODUCTS_DIR =/ {print $3; exit}')"
WORK="$(mktemp -d)"
cleanup() {
    # Only the throwaway ID's leftovers, never the installed app's.
    defaults delete "$RUN_ID" >/dev/null 2>&1 || true
    rm -rf "$WORK" "$HOME/Library/Preferences/$RUN_ID.plist" "$HOME/Library/Saved Application State/$RUN_ID.savedState"
}
trap cleanup EXIT

cp -R "$PRODUCTS/EchoNode.app" "$WORK/EchoNode.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $RUN_ID" "$WORK/EchoNode.app/Contents/Info.plist"
codesign --force --deep --sign - "$WORK/EchoNode.app" >/dev/null 2>&1

# Reading the real domain is safe; this proves the run left it alone.
before="$(defaults export "$REAL_ID" - 2>/dev/null | shasum || true)"

# `open` rather than running the binary: launched by LaunchServices the app
# comes to the front, so its window is key and draws in its active state.
( sleep 120; pkill -f "$WORK/EchoNode.app/Contents/MacOS" 2>/dev/null ) &
WATCHDOG_PID=$!
disown
open -n -W -a "$WORK/EchoNode.app" --args -EchoNodeScreenshots "$OUT" -AppleLanguages "(en)" -AppleLocale en_US
kill "$WATCHDOG_PID" 2>/dev/null || true

after="$(defaults export "$REAL_ID" - 2>/dev/null | shasum || true)"
[ "$before" = "$after" ] || { echo "error: the real defaults domain changed during the run" >&2; exit 1; }
[ ! -f "$OUT/ERROR.txt" ] || { cat "$OUT/ERROR.txt" >&2; rm "$OUT/ERROR.txt"; exit 1; }
for name in settings-{general,dictation,text,apps,library}.png menu-bar.png; do
    [ -f "$OUT/$name" ] || { echo "error: $name was not written" >&2; exit 1; }
done

# Lossless recompression, if Pillow is around. (A 256-colour palette is a fifth of
# the size but merges the near-white card and window greys.)
(cd "$OUT" && python3 - "$OUT") <<'PY'
import pathlib, sys
try:
    from PIL import Image
except ImportError:
    print("note: Pillow is not installed; the PNGs are left unoptimised")
    sys.exit(0)
for path in [*pathlib.Path(sys.argv[1]).glob("settings-*.png"), pathlib.Path(sys.argv[1]) / "menu-bar.png"]:
    Image.open(path).save(path, optimize=True)
PY
ls -l "$OUT"/settings-*.png "$OUT/menu-bar.png"
