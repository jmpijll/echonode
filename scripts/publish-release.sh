#!/bin/bash
# Publishes a release in the order that cannot expose a broken one (ADR 0009):
# upload everything to a draft, download it back and compare checksums, publish
# it as the latest release, then fetch the appcast the way an installed
# EchoNode does (anonymously) and require it to be the file that was uploaded.
#
#   scripts/publish-release.sh <vX.Y.Z> <title> <release-notes.md> <EchoNode-X.Y.Z.dmg> [appcast.xml]
#   scripts/publish-release.sh --self-test
#
# Used by .github/workflows/release.yml and scripts/release-local.sh. Without an
# appcast (an ad-hoc fork build, which must never be an update) only the DMG is
# published and the anonymous check is skipped. The repository is $GH_REPO
# (default jmpijll/echonode), the variable gh itself reads. The tag must already
# exist: nothing here creates one.
#
# A failure before the release is published removes the draft this run created
# (never a release that already existed, and only while it is still a draft), so
# a retry starts clean. A failure of the final check leaves the release published
# and exits non-zero: Sparkle feeds for the new version are not being served yet.
set -euo pipefail

FEED_NAME=appcast.xml
TMP=""
TAG=""
DRAFTED=0
PUBLISHED=0

fail() {
  echo "error: $*" >&2
  exit 1
}

sha256() {
  shasum -a 256 "$1" | cut -d' ' -f1
}

cleanup() {
  local status=$?
  trap - EXIT
  [ -z "$TMP" ] || rm -rf "$TMP"
  if [ "$status" -ne 0 ] && [ "$DRAFTED" -eq 1 ] && [ "$PUBLISHED" -eq 0 ]; then
    # Only ever remove what is still a draft: if the publish call failed after it took effect, keep the release.
    if [ "$(gh release view "$TAG" --repo "$REPO" --json isDraft --jq .isDraft 2> /dev/null || true)" = true ]; then
      if gh release delete "$TAG" --repo "$REPO" --yes > /dev/null 2>&1; then
        echo "The draft release $TAG was removed; nothing was published." >&2
      else
        echo "warning: could not remove the draft release $TAG. Delete it by hand before retrying: gh release delete $TAG --repo $REPO" >&2
      fi
    fi
  fi
  exit "$status"
}

# The assets of the draft, downloaded again, must be byte-identical to the files that were verified.
check_draft() {
  local asset name expected actual
  TMP="$(mktemp -d)"
  gh release download "$TAG" --repo "$REPO" --dir "$TMP"
  expected="$(for asset in "$@"; do basename "$asset"; done | sort)"
  actual="$(ls "$TMP" | sort)"
  [ "$expected" = "$actual" ] || fail "the draft holds [$(echo "$actual" | tr '\n' ' ')] instead of [$(echo "$expected" | tr '\n' ' ')]."
  for asset in "$@"; do
    name="$(basename "$asset")"
    [ "$(sha256 "$asset")" = "$(sha256 "$TMP/$name")" ] || fail "$name in the draft differs from the file that was verified."
  done
}

# What an installed app downloads: no credentials, GitHub's own "latest" redirect.
check_feed() {
  local feed="$1" url="https://github.com/$REPO/releases/latest/download/$FEED_NAME" attempt
  for attempt in 1 2 3 4 5 6; do
    if curl -q -fsSL --max-time 120 -o "$TMP/served.xml" "$url" 2> /dev/null && cmp -s "$feed" "$TMP/served.xml"; then
      echo "$url serves the uploaded appcast."
      return 0
    fi
    [ "$attempt" -eq 6 ] || sleep "${PUBLISH_RETRY_SLEEP:-10}"
  done
  echo "error: $TAG is PUBLISHED, but $url does not serve the appcast that was uploaded." >&2
  echo "       Installed apps will not be offered this update, or will be offered a stale one." >&2
  echo "       Check the release's assets; re-upload with: gh release upload $TAG $FEED_NAME --clobber --repo $REPO" >&2
  return 1
}

publish() {
  TAG="$1"
  local title="$2" notes="$3" dmg="$4" appcast="${5:-}" asset
  local assets=("$dmg")
  REPO="${GH_REPO:-jmpijll/echonode}"
  [[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "invalid tag '$TAG'."
  if [ -n "$appcast" ]; then
    [ "$(basename "$appcast")" = "$FEED_NAME" ] || fail "the appcast must be named $FEED_NAME: the app's feed URL names it."
    assets+=("$appcast")
  fi
  for asset in "${assets[@]}" "$notes"; do
    [ -s "$asset" ] || fail "missing or empty: $asset"
  done
  trap cleanup EXIT

  if gh release view "$TAG" --repo "$REPO" > /dev/null 2>&1; then
    fail "a release for $TAG already exists. Not touching it."
  fi
  echo "==> Creating the draft release $TAG"
  DRAFTED=1
  gh release create "$TAG" "${assets[@]}" --repo "$REPO" --verify-tag --draft --title "$title" --notes-file "$notes"
  echo "==> Comparing the draft's assets with the verified files"
  check_draft "${assets[@]}"
  echo "==> Publishing $TAG as the latest release"
  gh release edit "$TAG" --repo "$REPO" --draft=false --latest
  PUBLISHED=1
  if [ -n "$appcast" ]; then
    echo "==> Fetching the published appcast anonymously"
    check_feed "$appcast"
  fi
}

# gh and curl are replaced by scripts that keep a release in a folder, so every path can be run offline.
self_test() {
  local work stub status=0
  work="$(cd "$(mktemp -d)" && pwd -P)"
  # shellcheck disable=SC2064 # expand $work now: it is out of scope when the trap fires
  trap "rm -rf '$work'" EXIT
  stub="$work/bin"
  mkdir -p "$stub"
  cat > "$stub/gh" << 'STUB'
#!/bin/bash
state="$STUB_STATE"
case "$1 $2" in
  "release view")
    [ -f "$state/exists" ] || exit 1
    case " $* " in *" --json "*) cat "$state/draft" ;; esac ;;
  "release create")
    echo "create $*" >> "$state/calls"
    touch "$state/exists"
    echo true > "$state/draft"
    mkdir -p "$state/remote"
    for arg in "${@:4}"; do # the assets come right after the tag, before the first flag
      case "$arg" in -*) break ;; esac
      cp "$arg" "$state/remote/"
    done ;;
  "release download")
    dir=""
    while [ $# -gt 0 ]; do [ "$1" = --dir ] && dir="$2"; shift; done
    cp "$state"/remote/* "$dir/"
    [ -z "${STUB_CORRUPT:-}" ] || printf x >> "$dir/$STUB_CORRUPT" ;;
  "release edit")
    echo "edit $*" >> "$state/calls"
    echo false > "$state/draft" ;;
  "release delete")
    echo "delete $*" >> "$state/calls"
    rm -f "$state/exists" ;;
  *) echo "unexpected gh call: $*" >&2; exit 99 ;;
esac
STUB
  cat > "$stub/curl" << 'STUB'
#!/bin/bash
echo "curl $*" >> "$STUB_STATE/calls"
[ -z "${STUB_NO_FEED:-}" ] || exit 22
while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
printf '%s' "${STUB_SERVED:-}" > "$out"
[ -n "${STUB_SERVED:-}" ] || cp "$STUB_STATE/remote/appcast.xml" "$out"
STUB
  chmod +x "$stub/gh" "$stub/curl"
  printf 'dmg' > "$work/EchoNode-1.2.3.dmg"
  printf '<rss/>' > "$work/appcast.xml"
  printf 'notes' > "$work/notes.md"

  # name, expected status, "calls that must appear", "calls that must not", then env assignments.
  run() {
    local name="$1" want="$2" yes="$3" no="$4" got call
    shift 4
    export STUB_STATE="$work/state-$name"
    mkdir -p "$STUB_STATE"
    : > "$STUB_STATE/calls"
    set +e # `||` would switch errexit off inside the subshell, which is the behavior under test
    (
      set -e
      export PATH="$stub:$PATH" GH_REPO=test/repo PUBLISH_RETRY_SLEEP=0
      for assignment in "$@"; do export "${assignment?}"; done
      [ "${EXISTING:-}" != 1 ] || { touch "$STUB_STATE/exists"; echo false > "$STUB_STATE/draft"; }
      publish_args=("v1.2.3" "EchoNode 1.2.3" "$work/notes.md" "$work/EchoNode-1.2.3.dmg")
      [ "${NO_APPCAST:-}" = 1 ] || publish_args+=("$work/appcast.xml")
      publish "${publish_args[@]}"
    ) > "$STUB_STATE/out" 2>&1
    got=$?
    set -e
    [ "$((got != 0))" = "$want" ] || { echo "self-test $name: exit status $got, wanted failure=$want" >&2; sed 's/^/    /' "$STUB_STATE/out" >&2; status=1; }
    for call in $yes; do
      grep -q -- "$call" "$STUB_STATE/calls" || { echo "self-test $name: missing call '$call'" >&2; status=1; }
    done
    for call in $no; do
      ! grep -q -- "$call" "$STUB_STATE/calls" || { echo "self-test $name: unexpected call '$call'" >&2; status=1; }
    done
  }

  run published 0 "create.*--draft edit.*--draft=false.*--latest curl" "delete" STUB_SERVED=
  run no-appcast 0 "create edit" "delete curl" NO_APPCAST=1 STUB_NO_FEED=1
  run corrupt-download 1 "create delete" "edit curl" STUB_CORRUPT=EchoNode-1.2.3.dmg
  run corrupt-feed 1 "create delete" "edit" STUB_CORRUPT=appcast.xml
  run already-released 1 "" "create edit delete" EXISTING=1
  run stale-feed 1 "edit curl" "delete" STUB_SERVED=old
  run feed-missing 1 "edit curl" "delete" STUB_NO_FEED=1
  [ "$status" -eq 0 ] || exit 1
  echo "publish-release self-test: ok"
}

if [ "${1:-}" = --self-test ]; then
  self_test
elif [ $# -ge 4 ] && [ $# -le 5 ]; then
  publish "$@"
else
  echo "usage: $0 <vX.Y.Z> <title> <release-notes.md> <EchoNode-X.Y.Z.dmg> [appcast.xml] | --self-test" >&2
  exit 2
fi
