APP_NAME := TFTRecorder
EXECUTABLE := TFTRecorderApp
DIST_DIR := dist
APP_BUNDLE := $(DIST_DIR)/$(APP_NAME).app
CONTENTS := $(APP_BUNDLE)/Contents
MACOS_DIR := $(CONTENTS)/MacOS
PLIST_SRC := Resources/Info.plist
RELEASE_BIN := .build/release/$(EXECUTABLE)

# Code signing identity. Defaults to ad-hoc (`-`), which is fine for one-off
# builds but produces a new CDHash every time — macOS TCC treats each build as
# a new app and re-prompts for Screen Recording permission. Override with a
# stable identity (Apple Development, Developer ID, or self-signed cert) to
# make permissions persist across rebuilds. Example:
#   export SIGNING_IDENTITY="Apple Development: you@example.com (TEAMID)"
#   make install
SIGNING_IDENTITY ?= -

.PHONY: all build release app install run test clean

all: build

build:
	swift build

release:
	swift build --configuration release

test:
	swift run TFTRecorderTests

app: release
	rm -rf $(APP_BUNDLE)
	mkdir -p $(MACOS_DIR)
	cp $(RELEASE_BIN) $(MACOS_DIR)/$(APP_NAME)
	cp $(PLIST_SRC) $(CONTENTS)/Info.plist
	codesign --force --deep --sign "$(SIGNING_IDENTITY)" $(APP_BUNDLE)
	@echo "Built $(APP_BUNDLE)"

install: app
	rm -rf /Applications/$(APP_NAME).app
	cp -R $(APP_BUNDLE) /Applications/
	@echo "Installed to /Applications/$(APP_NAME).app"

run: app
	open $(APP_BUNDLE)

clean:
	swift package clean
	rm -rf $(DIST_DIR)
