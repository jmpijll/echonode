#!/bin/bash
# Bootstrap the EchoNode development environment.
# Installs build tooling via Homebrew and generates the Xcode project.
set -euo pipefail

if ! command -v brew >/dev/null 2>&1; then
  echo "error: Homebrew is required — install it from https://brew.sh" >&2
  exit 1
fi

deps=(xcodegen create-dmg)
for dep in "${deps[@]}"; do
  if command -v "$dep" >/dev/null 2>&1; then
    echo "✓ $dep already installed"
  else
    echo "→ installing $dep"
    brew install "$dep"
  fi
done

# SwiftLint and SwiftFormat must match the versions `make lint` expects, and
# Homebrew can't pin versions, so they come from the official release binaries.
if scripts/lint-tools.sh check 2>/dev/null; then
  echo "✓ swiftlint and swiftformat are the required versions"
else
  echo "→ installing the pinned swiftlint and swiftformat into .tools/bin"
  scripts/lint-tools.sh install
fi

# project.yml uses package traits, which XcodeGen only writes from 2.46.0.
xcodegen_version() { xcodegen --version | sed -nE 's/^Version: *([0-9][0-9.]*).*/\1/p'; }
if [ "$(printf '%s\n2.46.0\n' "$(xcodegen_version)" | sort -V | head -n1)" != "2.46.0" ]; then
  echo "→ upgrading xcodegen $(xcodegen_version) (2.46.0 or newer is required)"
  brew upgrade xcodegen
  if [ "$(printf '%s\n2.46.0\n' "$(xcodegen_version)" | sort -V | head -n1)" != "2.46.0" ]; then
    echo "error: xcodegen $(xcodegen_version) is still older than 2.46.0" >&2
    exit 1
  fi
fi

echo "→ generating EchoNode.xcodeproj"
scripts/generate-project.sh

echo "Done. Open EchoNode.xcodeproj or run 'make build'."
