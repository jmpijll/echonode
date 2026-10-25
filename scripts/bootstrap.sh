#!/bin/bash
# Bootstrap the EchoNode development environment.
# Installs build tooling via Homebrew and generates the Xcode project.
set -euo pipefail

if ! command -v brew >/dev/null 2>&1; then
  echo "error: Homebrew is required — install it from https://brew.sh" >&2
  exit 1
fi

deps=(xcodegen swiftlint swiftformat create-dmg)
for dep in "${deps[@]}"; do
  if command -v "$dep" >/dev/null 2>&1; then
    echo "✓ $dep already installed"
  else
    echo "→ installing $dep"
    brew install "$dep"
  fi
done

echo "→ generating EchoNode.xcodeproj"
xcodegen generate

echo "Done. Open EchoNode.xcodeproj or run 'make build'."
