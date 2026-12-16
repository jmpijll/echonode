#!/bin/bash
# Packages a built EchoNode.app into the release DMG: the app, an Applications
# link, and the Finder window layout stored in scripts/dmg-layout.DS_Store
# (500x320 window, 100-pt icons, app at 140,150, Applications at 360,150).
# Then it mounts the finished image and checks what a user will get.
#
# Usage: scripts/make-dmg.sh <EchoNode.app> <version> <output.dmg>
#        scripts/make-dmg.sh --self-test
#
# It never scripts Finder. Arranging the window through Finder needs Automation
# access and timed out on a release Mac, so the layout is checked in instead.
# To change it, arrange a mounted read-write image in Finder and copy that
# volume's .DS_Store over scripts/dmg-layout.DS_Store.
set -euo pipefail

LAYOUT="$(cd "$(dirname "$0")" && pwd)/dmg-layout.DS_Store"
STAGE=""
WORK=""
MOUNT=""

cleanup() {
  if [ -n "$MOUNT" ] && ! detach "$MOUNT"; then
    # Never delete through a mounted image.
    echo "warning: could not detach $MOUNT; left ${WORK:-it} in place" >&2
    WORK=""
  fi
  [ -z "$STAGE" ] || rm -rf "$STAGE"
  [ -z "$WORK" ] || rm -rf "$WORK"
}
trap cleanup EXIT

fail() {
  echo "error: $1" >&2
  exit 1
}

detach() {
  mount | grep -qF " on $1 (" || return 0
  hdiutil detach "$1" -quiet 2>/dev/null || { sleep 2; hdiutil detach "$1" -force -quiet; }
}

make_dmg() {
  local app="$1" version="$2" out="$3"
  [ -d "$app" ] || fail "app not found: $app"
  [ -f "$LAYOUT" ] || fail "DMG layout not found: $LAYOUT"
  STAGE="$(mktemp -d)"
  # mktemp makes 0700, and the image root inherits it.
  chmod 755 "$STAGE"
  # ditto keeps the signature, the stapled ticket and extended attributes.
  ditto "$app" "$STAGE/EchoNode.app"
  ln -s /Applications "$STAGE/Applications"
  cp "$LAYOUT" "$STAGE/.DS_Store"
  rm -f "$out"
  hdiutil create -quiet -volname "EchoNode $version" -srcfolder "$STAGE" \
    -fs HFS+ -format UDZO -imagekey zlib-level=9 "$out"
  rm -rf "$STAGE"
  STAGE=""
  check_dmg "$app" "$version" "$out"
}

# Whatever held for the input app (signature, stapled ticket) must still hold
# for the copy inside the image.
check_dmg() {
  local app="$1" version="$2" dmg="$3" copy
  hdiutil verify -quiet "$dmg" || fail "hdiutil verify failed: $dmg"
  # Resolved, because the mount table lists /private/var, not /var.
  [ -n "$WORK" ] || WORK="$(cd "$(mktemp -d)" && pwd -P)"
  MOUNT="$WORK/mount"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$dmg"
  copy="$MOUNT/EchoNode.app"
  diff -rq --no-dereference "$app" "$copy" > /dev/null || fail "the app in the DMG differs from $app"
  [ "$(readlink "$MOUNT/Applications")" = /Applications ] || fail "Applications link missing from the DMG"
  cmp -s "$MOUNT/.DS_Store" "$LAYOUT" || fail "window layout missing from the DMG"
  [ "$(stat -f %Lp "$MOUNT")" = 755 ] || fail "DMG root is not mode 755"
  [ "$(diskutil info "$MOUNT" | awk -F': *' '/Volume Name/ {print $2}')" = "EchoNode $version" ] \
    || fail "DMG volume is not named 'EchoNode $version'"
  if codesign --verify --deep --strict "$app" 2> /dev/null; then
    codesign --verify --deep --strict "$copy" || fail "the app's signature does not verify inside the DMG"
  fi
  if xcrun stapler validate "$app" > /dev/null 2>&1; then
    xcrun stapler validate "$copy" > /dev/null || fail "the app's stapled ticket does not validate inside the DMG"
  fi
  detach "$MOUNT" || fail "could not detach $MOUNT"
  MOUNT=""
}

self_test() {
  local app
  WORK="$(cd "$(mktemp -d)" && pwd -P)"
  app="$WORK/EchoNode.app"
  mkdir -p "$app/Contents/MacOS"
  printf '#!/bin/sh\nexit 0\n' > "$app/Contents/MacOS/EchoNode"
  chmod +x "$app/Contents/MacOS/EchoNode"
  plutil -create xml1 "$app/Contents/Info.plist"
  plutil -insert CFBundleExecutable -string EchoNode "$app/Contents/Info.plist"
  plutil -insert CFBundleIdentifier -string com.jmpijll.EchoNode.dmg-self-test "$app/Contents/Info.plist"
  # Ad-hoc signed, so the signature check inside the image runs too.
  codesign --sign - "$app"
  make_dmg "$app" 0.0.0 "$WORK/test.dmg"
  echo "make-dmg self-test: ok"
}

if [ "${1:-}" = --self-test ]; then
  self_test
elif [ $# -eq 3 ]; then
  make_dmg "$1" "$2" "$3"
else
  echo "usage: $0 <EchoNode.app> <version> <output.dmg> | --self-test" >&2
  exit 2
fi
