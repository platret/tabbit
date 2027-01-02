# Tabbit developer commands. Requires Xcode 26+ and XcodeGen (brew install xcodegen).
DERIVED ?= build/DerivedData
CONFIG ?= Debug
APP = $(DERIVED)/Build/Products/$(CONFIG)/Tabbit.app

.PHONY: project build test run clean release publish

project:
	xcodegen generate --quiet

build: project
	xcodebuild -project Tabbit.xcodeproj -scheme Tabbit -configuration $(CONFIG) -derivedDataPath $(DERIVED) -destination 'platform=macOS,arch=arm64' -quiet build

test: project
	xcodebuild -project Tabbit.xcodeproj -scheme Tabbit -derivedDataPath $(DERIVED) -destination 'platform=macOS,arch=arm64' -quiet test

run: build
	open "$(APP)"

clean:
	rm -rf build Tabbit.xcodeproj

# Signed, notarised build/release/Tabbit.dmg (needs a Developer ID certificate; see scripts/release/release.sh).
release:
	scripts/release/release.sh

# Puts what `make release` built out: tag, GitHub release, Homebrew cask, then main. Asks once before it starts.
publish:
	scripts/release/publish.sh
