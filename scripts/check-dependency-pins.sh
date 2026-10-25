#!/bin/bash
# Fails when the app's SwiftPM pins (project.yml) and the standalone
# validation harness (Tools/ValidationHarness/Package.swift + Package.resolved)
# disagree, or when either side uses a version range instead of an exact pin.
# Offline and cheap: it only parses the checked-in manifests.
set -euo pipefail
cd "$(dirname "$0")/.."

project=project.yml
manifest=Tools/ValidationHarness/Package.swift
resolved=Tools/ValidationHarness/Package.resolved
status=0

fail() {
  echo "error: $*" >&2
  status=1
}

# "<repo-name> <version> <traits>" for every package in project.yml; a package
# pinned with anything but `exactVersion:` reports the version "RANGE", and one
# without a `traits:` key reports "default".
app_pins() {
  awk '
    /^packages:/ { in_packages = 1; next }
    /^[^ #]/ { in_packages = 0 }
    !in_packages { next }
    /^    url:/ { n = split($2, parts, "/"); name = parts[n]; sub(/\.git$/, "", name); version[name] = "RANGE"; traits[name] = "default"; next }
    /^    exactVersion:/ { gsub(/"/, "", $2); version[name] = $2; next }
    /^    traits:/ { value = $0; sub(/^    traits: */, "", value); gsub(/ /, "", value); traits[name] = (value == "" ? "list" : value) }
    END { for (name in version) print name, version[name], traits[name] }
  ' "$project"
}

# "<repo-name> <version> <traits>" for every `.package(url:, exact:)` in the
# harness manifest; a dependency without `exact:` reports "RANGE", and one
# without `traits:` reports "default".
harness_pins() {
  grep -E '\.package\(url:' "$manifest" | while IFS= read -r line; do
    name=$(sed -E 's|.*url: "[^"]*/([^"/]+)".*|\1|; s|\.git$||' <<<"$line")
    version=$(sed -nE 's|.*exact: "([^"]+)".*|\1|p' <<<"$line")
    traits=$(sed -nE 's|.*traits: (\[[^]]*\]).*|\1|p' <<<"$line" | tr -d ' ')
    echo "$name ${version:-RANGE} ${traits:-default}"
  done
}

# Version SwiftPM actually resolved for a package, from the harness lock file.
resolved_version() {
  awk -v want="$(tr '[:upper:]' '[:lower:]' <<<"$1")" '
    /"identity"/ { gsub(/[",]/, "", $3); id = tolower($3) }
    /"version"/ && id == want { gsub(/[",]/, "", $3); print $3; exit }
  ' "$resolved"
}

app=$(app_pins)
harness=$(harness_pins)

while read -r name version _; do
  [ "$version" = RANGE ] && fail "project.yml: $name is not pinned with exactVersion"
done <<<"$app"

while read -r name version traits; do
  [ "$version" = RANGE ] && fail "$manifest: $name is not pinned with exact:"
  app_version=$(awk -v n="$name" '$1 == n { print $2 }' <<<"$app")
  app_traits=$(awk -v n="$name" '$1 == n { print $3 }' <<<"$app")
  if [ -z "$app_version" ]; then
    fail "$manifest: $name is not a dependency of the app in project.yml"
  elif [ "$app_version" != "$version" ]; then
    fail "$name: project.yml pins $app_version but $manifest pins $version"
  elif [ "$app_traits" != "$traits" ]; then
    fail "$name: project.yml enables traits $app_traits but $manifest enables $traits"
  fi
  locked=$(resolved_version "$name")
  [ "$locked" = "$version" ] || fail "$name: $resolved records '${locked:-nothing}' but $manifest pins $version"
done <<<"$harness"

if [ "$status" -eq 0 ]; then
  echo "dependency pins agree (name version traits):" && sed 's/^/  /' <<<"$harness"
fi
exit "$status"
