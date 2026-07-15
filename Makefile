.PHONY: generate build test lint format

XCODEBUILD_FLAGS = -project EchoNode.xcodeproj -scheme EchoNode -destination 'platform=macOS,arch=arm64'

generate:
	xcodegen generate

# Local builds sign with the Developer ID identity from project.yml (ADR
# 0008) so TCC grants survive rebuilds. Building on a machine without the
# certificate: pass the old overrides manually —
#   make build XCODEBUILD_FLAGS="$(XCODEBUILD_FLAGS) CODE_SIGNING_ALLOWED=NO"
# (CI does its own equivalent in ci.yml and is unaffected by this default.)
build: generate
	xcodebuild build $(XCODEBUILD_FLAGS)

test: generate
	xcodebuild test $(XCODEBUILD_FLAGS)

lint:
	swiftlint --strict
	swiftformat --lint .

format:
	swiftformat .
