#!/bin/bash
# Rebuild the measured pre-fix policy in a temporary source tree, no inference.
set -euo pipefail
cd "$(dirname "$0")/../.."
repo_root="$PWD"
output="${1:-$repo_root/Tools/PolishBench/results/long-dictation/before-rebuilt}"
if [[ -e "$output" ]]; then
  echo "Refusing to overwrite $output" >&2
  exit 1
fi
mkdir -p "$(dirname "$output")"
output="$(cd "$(dirname "$output")" && pwd)/$(basename "$output")"
scratch="$(mktemp -d /tmp/echonode-polish-control.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT
git archive 1db5b880671cf43c4f3d8205b74a71c8681d6e26 \
  EchoNode/Core/Enhancement Tools/PolishBench \
  Tools/ValidationHarness/Sources/HarnessCore/WER.swift | tar -x -C "$scratch"
cd "$scratch"
git apply --unidiff-zero "$repo_root/Tools/PolishBench/control-trace.patch"
Tools/PolishBench/build.sh
cp Tools/PolishBench/.build/polish-bench "$output"
echo "Pre-fix benchmark: $output"
