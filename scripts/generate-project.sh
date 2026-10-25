#!/bin/bash
# Generates EchoNode.xcodeproj and fails unless the result carries what
# project.yml asks for. XcodeGen older than 2.46.0 accepts `traits:` on a
# package and silently drops it, which would link FluidAudio's unused
# NemoTextProcessing library again (about 22 MB) with every other check green.
set -euo pipefail
cd "$(dirname "$0")/.."

required=2.46.0
installed=$(xcodegen --version 2>/dev/null | sed -nE 's/^Version: *([0-9][0-9.]*).*/\1/p')
if [ -z "$installed" ]; then
  echo "error: xcodegen is not installed or its version could not be read; run scripts/bootstrap.sh" >&2
  exit 1
fi
if [ "$(printf '%s\n%s\n' "$required" "$installed" | sort -V | head -n1)" != "$required" ]; then
  echo "error: XcodeGen $installed is too old; project.yml needs $required or newer for package traits. Run: brew upgrade xcodegen" >&2
  exit 1
fi

xcodegen generate "$@"
python3 -I scripts/check_dependency_pins.py --generated
