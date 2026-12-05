APP_NAME := TFT Screen Recorder
BUNDLE_EXECUTABLE := TFTScreenRecorder
EXECUTABLE := TFTRecorderApp
DIST_DIR := dist
APP_BUNDLE := $(DIST_DIR)/$(APP_NAME).app
CONTENTS := $(APP_BUNDLE)/Contents
MACOS_DIR := $(CONTENTS)/MacOS
PLIST_SRC := Resources/Info.plist

# Code signing identity. Defaults to ad-hoc (`-`), which is fine for one-off
# builds but produces a new CDHash every time — macOS TCC treats each build as
# a new app and re-prompts for Screen Recording permission. Override with a
# stable identity (Apple Development, Developer ID, or self-signed cert) to
# make permissions persist across rebuilds. Example:
#   export SIGNING_IDENTITY="Apple Development: you@example.com (TEAMID)"
#   make install
SIGNING_IDENTITY ?= -
# Extra codesign flags; scripts/release.sh adds the hardened runtime and a
# secure timestamp, which notarization requires.
CODESIGN_FLAGS ?=
# Architectures to build, e.g. "arm64 x86_64" for a universal binary. Empty
# builds for this Mac only.
ARCHS ?=
ARCH_FLAGS := $(foreach arch,$(ARCHS),--arch $(arch))

.PHONY: all build release app install run test clean

all: build

build:
	swift build

release:
	swift build --configuration release $(ARCH_FLAGS)

# Command Line Tools ship the Swift Testing macro plugin outside the compiler's
# default search path; Xcode's toolchain finds it on its own.
TESTING_PLUGINS := $(shell xcode-select -p)/usr/lib/swift/host/plugins/testing
SWIFT_TEST_FLAGS := $(if $(wildcard $(TESTING_PLUGINS)),-Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS))

# Extra arguments for swift test, e.g. TEST_ARGS=--no-parallel.
TEST_ARGS ?=

test:
	swift test $(SWIFT_TEST_FLAGS) $(TEST_ARGS)

# The bundle holds one executable and no nested code, so it is signed as a
# whole without --deep.
app: release
	rm -rf "$(APP_BUNDLE)"
	mkdir -p "$(MACOS_DIR)"
	cp "$$(swift build --configuration release $(ARCH_FLAGS) --show-bin-path)/$(EXECUTABLE)" "$(MACOS_DIR)/$(BUNDLE_EXECUTABLE)"
	cp $(PLIST_SRC) "$(CONTENTS)/Info.plist"
	mkdir -p "$(CONTENTS)/Resources"
	cp -R Resources/en.lproj Resources/ja.lproj "$(CONTENTS)/Resources/"
	codesign --force $(CODESIGN_FLAGS) --sign "$(SIGNING_IDENTITY)" "$(APP_BUNDLE)"
	@echo "Built $(APP_BUNDLE)"

install: app
	rm -rf "/Applications/$(APP_NAME).app"
	cp -R "$(APP_BUNDLE)" /Applications/
	@echo "Installed to /Applications/$(APP_NAME).app"

run: app
	open "$(APP_BUNDLE)"

clean:
	swift package clean
	rm -rf $(DIST_DIR)
