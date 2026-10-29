.PHONY: generate build test lint check-pins format release-local validate

XCODEBUILD_FLAGS = -project EchoNode.xcodeproj -scheme EchoNode -destination 'platform=macOS,arch=arm64'
VALIDATION_SWIFT_FLAGS ?=

generate:
	scripts/generate-project.sh

# Local builds sign with the Developer ID identity from project.yml (ADR
# 0008) so TCC grants survive rebuilds. Building on a machine without the
# certificate: pass the old overrides manually —
#   make build XCODEBUILD_FLAGS="$(XCODEBUILD_FLAGS) CODE_SIGNING_ALLOWED=NO"
# (CI does its own equivalent in ci.yml and is unaffected by this default.)
build: generate
	xcodebuild build $(XCODEBUILD_FLAGS)

test: generate
	xcodebuild test $(XCODEBUILD_FLAGS)

# App (project.yml) and validation harness must pin the same SDK versions
# exactly, so the release gate measures what the app ships.
check-pins:
	python3 -I scripts/check_dependency_pins.py
	python3 -I scripts/check_dependency_pins.py --self-test

lint: check-pins
	swiftlint --strict
	swiftformat --lint .

format:
	swiftformat .

# M46's pre-tag regression gate: runs the synthetic clean subset through every
# engine (Apple Speech through both its batch and streaming path) and diffs
# mean WER per engine × language against the checked-in
# baseline (Tools/ValidationHarness/baseline.json). Fails closed (exit 2) on a
# missing baseline, a baseline cell absent from the run, skipped input, an
# engine/recognition error, or any cell regressing beyond tolerance. Needs
# this machine's downloaded models — never part of CI or `make test`. Run
# before tagging any release. Baseline re-recording is deliberate only
# (`bench --write-baseline`), never done by this target.
validate:
	cd Tools/ValidationHarness && swift run $(VALIDATION_SWIFT_FLAGS) -c release ValidationHarness regression

# Builds, signs, (optionally) notarizes, packages, and publishes a release
# DMG locally — for use while .github/workflows/release.yml is paused (see
# docs/HANDOFF.md). Requires the vX.Y.Z tag to already exist and be pushed.
#   make release-local VERSION=1.9.0
#   NOTARY_PROFILE=<profile> make release-local VERSION=1.9.0   # notarized
release-local:
	scripts/release-local.sh $(VERSION)
