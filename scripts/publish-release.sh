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
  actual="$(find "$TMP" -mindepth 1 -maxdepth 1 -exec basename {} \; | sort)"
  [ "$expected" = "$actual" ] || fail "the draft holds [$(echo "$actual" | tr '\n' ' ')] instead of [$(echo "$expected" | tr '\n' ' ')]."
  for asset in "$@"; do
    name="$(basename "$asset")"
    [ "$(sha256 "$asset")" = "$(sha256 "$TMP/$name")" ] || fail "$name in the draft differs from the file that was verified."
  done
}

# Is version $1 strictly newer than $2? Both X.Y.Z, compared per component as numbers.
is_newer() {
  local i
  local -a new old
  IFS=. read -r -a new <<< "$1"
  IFS=. read -r -a old <<< "$2"
  for i in 0 1 2; do
    if ((10#${new[i]} > 10#${old[i]})); then return 0; fi
    if ((10#${new[i]} < 10#${old[i]})); then return 1; fi
  done
  return 1
}

# Publishing makes the release "latest", which is what installed apps follow, so it must never move backwards.
require_newer_than_latest() {
  local latest
  if ! latest="$(gh release view --repo "$REPO" --json tagName --jq .tagName 2>&1)"; then
    case "$latest" in
      *"not found"* | *"HTTP 404"*) return 0 ;; # no release yet
      *) fail "could not read the latest release of $REPO: $latest" ;;
    esac
  fi
  [[ "$latest" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "the latest release's tag '$latest' is not vX.Y.Z; not publishing over it."
  is_newer "${TAG#v}" "${latest#v}" && return 0
  echo "error: $TAG is not newer than the latest release, $latest, and publishing would make it the latest." >&2
  echo "       Installed apps follow \"latest\", so this never happens by script. To roll back on purpose, do it by hand:" >&2
  echo "       upload and verify the older release's assets in a draft, run gh release edit <tag> --repo $REPO --draft=false --latest," >&2
  echo "       then check that releases/latest/download/appcast.xml serves the feed you meant." >&2
  exit 1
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
  if [ -z "$appcast" ] && [ "$REPO" = jmpijll/echonode ]; then
    fail "refusing to publish a release of $REPO without an appcast: installed apps would never be offered it."
  fi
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
  require_newer_than_latest
  echo "==> Creating the draft release $TAG"
  # DRAFTED is set only once create has succeeded, so a failed or unclear create never deletes anything.
  gh release create "$TAG" "${assets[@]}" --repo "$REPO" --verify-tag --draft --title "$title" --notes-file "$notes" \
    || fail "creating the draft failed. If a draft for $TAG was left behind, check it and delete it by hand: gh release delete $TAG --repo $REPO"
  DRAFTED=1
  echo "==> Comparing the draft's assets with the verified files"
  check_draft "${assets[@]}"
  require_newer_than_latest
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
    case "$3" in --*) # no tag: the latest release
      [ -n "${STUB_LATEST:-}" ] || { echo "release not found" >&2; exit 1; }
      echo "$STUB_LATEST"; exit 0 ;;
    esac
    case " $* " in *" --json "*) ;; *) [ -z "${STUB_VIEW_BLIND:-}" ] || exit 1 ;; esac # the existence check cannot see it
    [ -f "$state/exists" ] || exit 1
    case " $* " in *" --json "*) cat "$state/draft" ;; esac ;;
  "release create")
    echo "create $*" >> "$state/calls"
    [ -z "${STUB_CREATE_FAIL:-}" ] || exit 1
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
      [ -z "${EXISTING:-}" ] || { touch "$STUB_STATE/exists"; [ "$EXISTING" = draft ] && echo true > "$STUB_STATE/draft" || echo false > "$STUB_STATE/draft"; }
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
  run older-version 1 "" "create edit delete" STUB_LATEST=v1.3.0
  run same-version 1 "" "create edit delete" STUB_LATEST=v1.2.3
  run numeric-order 1 "" "create edit delete" STUB_LATEST=v1.2.10
  run newer-version 0 "create edit" "delete" STUB_LATEST=v1.2.2
  run newer-than-higher-minor-lower-major 0 "create edit" "delete" STUB_LATEST=v0.99.99
  run canonical-without-appcast 1 "" "create edit delete" GH_REPO=jmpijll/echonode NO_APPCAST=1
  run foreign-draft-kept 1 "create" "delete edit" EXISTING=draft STUB_VIEW_BLIND=1 STUB_CREATE_FAIL=1
  [ -f "$work/state-foreign-draft-kept/exists" ] || { echo "self-test foreign-draft-kept: the existing draft is gone" >&2; status=1; }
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
