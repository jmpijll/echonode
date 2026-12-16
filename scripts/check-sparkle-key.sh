#!/bin/bash
# Refuses to release an app that could not verify its own updates (ADR 0009).
#
#   scripts/check-sparkle-key.sh          checks the generated project's Release setting
#   scripts/check-sparkle-key.sh <key>    checks the given value instead
#
# SPARKLE_PUBLIC_ED_KEY becomes the app's SUPublicEDKey. It must be a Sparkle
# EdDSA public key (base64 of 32 bytes), not the placeholder project.yml carries
# until the owner's key is in. Both release paths run this before they build.
set -euo pipefail

if [ "$#" -gt 0 ]; then
  key="$1"
else
  cd "$(dirname "$0")/.."
  key="$(xcodebuild -project EchoNode.xcodeproj -scheme EchoNode -configuration Release -showBuildSettings 2>/dev/null |
    sed -nE 's/^ *SPARKLE_PUBLIC_ED_KEY = (.*)$/\1/p' | sort -u)"
fi

if ! printf '%s' "$key" | python3 -I -c '
import base64, binascii, sys
try:
    raw = base64.b64decode(sys.stdin.read(), validate=True)
except binascii.Error:
    sys.exit(1)
sys.exit(0 if len(raw) == 32 else 1)
'; then
  echo "error: SPARKLE_PUBLIC_ED_KEY ('${key}') is not a Sparkle EdDSA public key. Put the owner's public key in project.yml before releasing (ADR 0009)." >&2
  exit 1
fi
echo "Sparkle public key is set"
