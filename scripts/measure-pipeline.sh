#!/bin/bash
# Run the real dictation pipeline from a file without starting live app services.
# Uses an ad-hoc-signed DEBUG copy, isolated defaults and an in-memory store.
# Usage: scripts/measure-pipeline.sh <engine raw value> <audio file> [--polish]
set -euo pipefail
cd "$(dirname "$0")/.."
[ "$#" -ge 2 ] || { echo "Usage: $0 <engine> <audio file> [--polish]" >&2; exit 2; }
ENGINE="$1"
AUDIO="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve(strict=True))' "$2")"
shift 2
REPEATS="${REPETITIONS:-5}"
[[ "$REPEATS" =~ ^[0-9]+$ ]] && [ "$REPEATS" -ge 5 ] || { echo "REPETITIONS must be at least 5" >&2; exit 2; }
[ -n "${SKIP_BUILD:-}" ] || make generate build >/dev/null
PRODUCTS="$(xcodebuild -project EchoNode.xcodeproj -scheme EchoNode -destination 'platform=macOS,arch=arm64' \
    -showBuildSettings 2>/dev/null | awk '/^ *BUILT_PRODUCTS_DIR =/ {print $3; exit}')"
WORK="$(mktemp -d /tmp/echonode-latency.XXXXXX)"
cleanup() { python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$WORK"; }
trap cleanup EXIT
APP_SOURCE="${LATENCY_APP:-$PRODUCTS/EchoNode.app}"
ENTRY="$APP_SOURCE/Contents/MacOS/EchoNode"
[ ! -f "$APP_SOURCE/Contents/MacOS/EchoNode.debug.dylib" ] || ENTRY="$APP_SOURCE/Contents/MacOS/EchoNode.debug.dylib"
rg -a -q -- '-EchoNodeLatency' "$ENTRY" || { echo "A DEBUG latency build is required" >&2; exit 2; }
rg -a -q -- 'Timing requires ECHONODE_VALIDATION_MODELS_DIRECTORY' "$ENTRY" || { echo "An isolation-aware DEBUG build is required" >&2; exit 2; }
MODEL_SOURCE="${ECHONODE_VALIDATION_MODELS_DIRECTORY:-$HOME/Library/Application Support/EchoNode/Models}"
[ -d "$MODEL_SOURCE" ] || { echo "Cached Models source is missing" >&2; exit 2; }
# APFS clones: the SDK may only modify this disposable copy, never its source.
cp -cR "$MODEL_SOURCE" "$WORK/Models"
export ECHONODE_VALIDATION_MODELS_DIRECTORY="$WORK/Models"
cp -R "$APP_SOURCE" "$WORK/EchoNode.app"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.jmpijll.EchoNode.latency' "$WORK/EchoNode.app/Contents/Info.plist"
codesign --force --deep --sign - "$WORK/EchoNode.app" >/dev/null 2>&1
for ((RUN=1; RUN<=REPEATS; RUN++)); do
    uptime
    while ! python3 -c 'import os; loads=os.getloadavg(); print("eligible_loads=", loads, flush=True); raise SystemExit(0 if loads[0] < 3 else 1)'; do
        sleep 120
        uptime
    done
    sandbox-exec -p '(version 1)(allow default)(deny network*)' "$WORK/EchoNode.app/Contents/MacOS/EchoNode" -EchoNodeLatency "$ENGINE" "$AUDIO" "$@"
done
uptime
