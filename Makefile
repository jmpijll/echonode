# Pinned SwiftLint and SwiftFormat from scripts/lint-tools.sh win over any
# other copy on PATH.
export PATH := $(CURDIR)/.tools/bin:$(PATH)

.PHONY: generate build test lint check-lint-tools check-pins check-notices format release-local validate coverage

XCODEBUILD_FLAGS = -project EchoNode.xcodeproj -scheme EchoNode -destination 'platform=macOS,arch=arm64'
VALIDATION_SWIFT_FLAGS ?=

generate:
	scripts/generate-project.sh

# Local builds sign with the Developer ID identity from project.yml (ADR
# 0008) so TCC grants survive rebuilds. Without that certificate in the
# keychain (contributors), build and test fall back to an unsigned, ad-hoc
# build automatically. Force either way with SIGNING_FLAGS=... on the command line.
SIGNING_TEAM := $(shell sed -n 's/^ *DEVELOPMENT_TEAM: *//p' project.yml | head -1)
SIGNING_FLAGS ?= $(shell security find-identity -v -p codesigning 2>/dev/null | grep -q '($(SIGNING_TEAM))' || echo CODE_SIGNING_ALLOWED=NO)

build: generate
	xcodebuild build $(XCODEBUILD_FLAGS) $(SIGNING_FLAGS)

test: generate
	xcodebuild test $(XCODEBUILD_FLAGS) $(SIGNING_FLAGS)

# Optional code-coverage report — never part of `make test`, because coverage
# instrumentation slows the suite down. Runs the tests into a throwaway result
# bundle, prints per-layer line coverage (Core/, App/, UI/) and, when given,
# enforces MIN_CORE / MIN_APP (percent): `make coverage MIN_CORE=80 MIN_APP=70`.
coverage: generate
	@set -e; \
	workdir="$$(mktemp -d)"; \
	trap 'rm -rf "$$workdir"' EXIT; \
	result_bundle="$$workdir/coverage.xcresult"; \
	xcodebuild test $(XCODEBUILD_FLAGS) $(SIGNING_FLAGS) -enableCodeCoverage YES \
		-resultBundlePath "$$result_bundle" -quiet; \
	python3 -I scripts/check_coverage.py --xcresult "$$result_bundle" \
		$(if $(MIN_CORE),--min-core $(MIN_CORE),) $(if $(MIN_APP),--min-app $(MIN_APP),)

# App (project.yml) and validation harness must pin the same SDK versions
# exactly, so the release gate measures what the app ships.
check-pins:
	python3 -I scripts/check_dependency_pins.py
	python3 -I scripts/check_dependency_pins.py --self-test

# `make lint` is only comparable between machines when the lint tools match.
# The CI Xcode picker, the release DMG builder, the appcast verifier and the
# release publisher self-test here too.
check-lint-tools:
	scripts/lint-tools.sh check
	scripts/ci-select-xcode.sh --self-test
	scripts/make-dmg.sh --self-test
	scripts/verify-appcast.swift --self-test
	scripts/publish-release.sh --self-test

check-notices: generate
	xcodebuild -resolvePackageDependencies $(XCODEBUILD_FLAGS)
	python3 -I scripts/check_dependency_pins.py --notices
	python3 -I scripts/check_dependency_pins.py --notices-self-test

lint: check-lint-tools check-pins check-notices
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
# DMG on this Mac: the manual alternative to the tag-triggered
# .github/workflows/release.yml. Use one or the other for a tag, never both —
# they both create the GitHub Release. Requires the vX.Y.Z tag to already
# exist and be pushed. Pushing it starts the workflow, so run
# `gh workflow disable Release` BEFORE pushing the tag, and re-enable it
# afterwards, also if this fails (docs/SIGNING.md).
#   make release-local VERSION=1.9.0
#   NOTARY_PROFILE=<profile> make release-local VERSION=1.9.0   # notarized
release-local:
	scripts/release-local.sh $(VERSION)
