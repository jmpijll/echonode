.PHONY: generate build test lint format

XCODEBUILD_FLAGS = -project EchoNode.xcodeproj -scheme EchoNode -destination 'platform=macOS,arch=arm64'

generate:
	xcodegen generate

build: generate
	xcodebuild build $(XCODEBUILD_FLAGS) CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=NO

test: generate
	xcodebuild test $(XCODEBUILD_FLAGS) CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=NO

lint:
	swiftlint --strict
	swiftformat --lint .

format:
	swiftformat .
