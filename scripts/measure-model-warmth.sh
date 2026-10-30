#!/bin/bash
# Isolated Foundation Models study; no app startup, speech models or user state.
# Usage: SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/results [study flags]
main() {
    set -euo pipefail
    cd "$(dirname "$0")/.."
    [ "$#" -ge 1 ] || { echo "Provide an output directory" >&2; exit 2; }
    STUDY_OUTPUT="$1"
    shift
    mkdir -p "$STUDY_OUTPUT"
    WORK="$(mktemp -d /tmp/echonode-model-warmth.XXXXXX)"
    LOCK=/tmp/echonode-heavy-bench.lock
    LOCK_HELD=0
    SAMPLER_PID=""
    cleanup() {
        touch "$WORK/stop-sampler"
        [ -z "$SAMPLER_PID" ] || wait "$SAMPLER_PID" || true
        python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$WORK"
        [ "$LOCK_HELD" = 0 ] || rmdir "$LOCK"
    }
    trap cleanup EXIT
    trap 'exit 143' TERM
    trap 'exit 130' INT
    [ ! -e /tmp/echonode-heavy-bench.next ] || { echo "Another worker reserved the next series" >&2; exit 2; }
    # A supervised run arrives prequalified and prepares its disposable copy
    # without holding the timing lock. Ordinary build-and-run callers still
    # serialize their build with other heavy work.
    if [ -z "${PREQUALIFIED:-}" ]; then
        mkdir "$LOCK" || { echo "Heavy benchmark lock is held" >&2; exit 2; }
        LOCK_HELD=1
    else
        [ -n "${SKIP_BUILD:-}" ] || { echo "Prequalified runs require SKIP_BUILD" >&2; exit 2; }
    fi
    [ -n "${SKIP_BUILD:-}" ] || make generate build >/dev/null
    PRODUCTS="$(xcodebuild -project EchoNode.xcodeproj -scheme EchoNode -destination 'platform=macOS,arch=arm64' \
        -showBuildSettings 2>/dev/null | awk '/^ *BUILT_PRODUCTS_DIR =/ {print $3; exit}')"
    cp -R "$PRODUCTS/EchoNode.app" "$WORK/EchoNode.app"
    rg -a -q -- '-EchoNodeModelWarmth' "$WORK/EchoNode.app/Contents/MacOS/EchoNode.debug.dylib" || { echo "A model-warmth DEBUG build is required" >&2; exit 2; }
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.jmpijll.EchoNode.model-warmth' "$WORK/EchoNode.app/Contents/Info.plist"
    codesign --force --deep --sign - "$WORK/EchoNode.app" >/dev/null 2>&1
    while ! python3 -c 'import os,subprocess; x=os.getloadavg(); p=int(subprocess.check_output(["sysctl","-n","kern.memorystatus_vm_pressure_level"])); print("eligible_loads=",x,"pressure=",p,flush=True); raise SystemExit(0 if x[0]<3 and p==1 else 1)'; do
        [ -z "${PREQUALIFIED:-}" ] || exit 75
        sleep 30
    done
    if [ "$LOCK_HELD" = 0 ]; then
        [ ! -e /tmp/echonode-heavy-bench.next ] || exit 75
        mkdir "$LOCK" || exit 75
        LOCK_HELD=1
    fi
    SAMPLER_FLAGS=()
    [ -z "${RESOURCE_ABORT_FILE:-}" ] || SAMPLER_FLAGS+=(--abort-file "$RESOURCE_ABORT_FILE")
    python3 Tools/LatencyAnalysis/sample_model_memory.py --output "$STUDY_OUTPUT/memory.jsonl" --stop-file "$WORK/stop-sampler" \
        --interval "${MEMORY_INTERVAL:-5}" --footprint-interval "${FOOTPRINT_INTERVAL:-15}" ${SAMPLER_FLAGS[@]+"${SAMPLER_FLAGS[@]}"} &
    SAMPLER_PID=$!
    sleep 10
    COLD_SETTLE_SECONDS="${COLD_SETTLE_SECONDS:-0}"
    python3 -c 'import math,sys; x=float(sys.argv[1]); sys.exit(0 if math.isfinite(x) and 0 <= x <= 1800 else 2)' "$COLD_SETTLE_SECONDS"
    sleep "$COLD_SETTLE_SECONDS"
    kill -0 "$SAMPLER_PID"
    sandbox-exec -p '(version 1)(allow default)(deny network*)' "$WORK/EchoNode.app/Contents/MacOS/EchoNode" -EchoNodeModelWarmth "$@" > "$STUDY_OUTPUT/probe.log" 2>&1
    sleep 35
    kill -0 "$SAMPLER_PID"
}
main "$@"; exit
