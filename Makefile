APP_NAME      := TouchBar Control
EXECUTABLE    := TouchBarControl
BUILD_DIR     := build
APP_BUNDLE    := $(BUILD_DIR)/$(APP_NAME).app
CONTENTS      := $(APP_BUNDLE)/Contents
INSTALL_DIR   := /Applications
CONFIG        := release
BUNDLE_ID     := com.enix.touchbarcontrol

# Code signing identity. Defaults to the valid Apple Development certificate for
# team N9HG25YR8L. The login keychain also holds an older expired certificate with
# the same name (SHA-1 4A58…AF3C); codesign automatically picks the unexpired one
# (SHA-1 9C9211BE…1395, valid until 2027-06-02).
# Override on the command line, e.g.:
#   make install SIGN_IDENTITY=-                                   # ad-hoc
#   make install SIGN_IDENTITY="Apple Distribution: GuanYuan Yu (N9HG25YR8L)"
SIGN_IDENTITY ?= Apple Development: Guan Yuan YU (UL85A22875)

# Direct distribution (Developer ID + notarization). See README "Direct distribution".
NOTARY_PROFILE ?= touchbar-notary
DIST_IDENTITY ?= $(shell security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1)

.PHONY: app build run install uninstall clean dist dist-package notary-login

app: build

build:
	swift build -c $(CONFIG)
	@BIN_DIR="$$(swift build -c $(CONFIG) --show-bin-path)"; \
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"; \
	cp "$$BIN_DIR/$(EXECUTABLE)" "$(CONTENTS)/MacOS/$(EXECUTABLE)"; \
	cp Resources/Info.plist "$(CONTENTS)/Info.plist"; \
	if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$(CONTENTS)/Resources/AppIcon.icns"; fi; \
	rm -rf "$(CONTENTS)/Resources/"*.lproj; \
	cp -R Resources/*.lproj "$(CONTENTS)/Resources/"; \
	codesign --force --sign "$(SIGN_IDENTITY)" --identifier "$(BUNDLE_ID)" --timestamp=none "$(APP_BUNDLE)" && \
	codesign --verify --strict "$(APP_BUNDLE)" && \
	echo "Built $(APP_BUNDLE) (signed with: $(SIGN_IDENTITY))"

run: build
	open "$(APP_BUNDLE)"

install: build
	@mkdir -p "$(INSTALL_DIR)"
	@rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	@cp -R "$(APP_BUNDLE)" "$(INSTALL_DIR)/$(APP_NAME).app"
	@echo "Installed $(INSTALL_DIR)/$(APP_NAME).app"

uninstall:
	@rm -rf "$(INSTALL_DIR)/$(APP_NAME).app" "$(APP_BUNDLE)"

# Universal build, Developer ID signing, hardened runtime, notarization and
# stapling. Requires a Developer ID Application certificate and a stored
# notarytool profile. Outputs dist/TouchBarControl-<version>.{zip,dmg}.
dist:
	./Scripts/distribute.sh --identity "$(DIST_IDENTITY)" --profile "$(NOTARY_PROFILE)"

# Same as dist but signs and packages without submitting to Apple (for testing).
dist-package:
	./Scripts/distribute.sh --identity "$(DIST_IDENTITY)" --profile "$(NOTARY_PROFILE)" --skip-notarize

# Store notarization credentials in the login keychain (prompts for an
# app-specific password). Usage: make notary-login APPLE_ID=you@example.com
notary-login:
	@if [ -z "$(APPLE_ID)" ]; then echo "Usage: make notary-login APPLE_ID=you@example.com"; exit 2; fi
	xcrun notarytool store-credentials "$(NOTARY_PROFILE)" --team-id "N9HG25YR8L" --apple-id "$(APPLE_ID)"

clean:
	swift package clean
	rm -rf "$(BUILD_DIR)" "$(DIST_DIR)" ".build"
