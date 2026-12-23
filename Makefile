APP_NAME=Spk
BUILD_DIR=.build/release
APP_BUNDLE=$(APP_NAME).app
CONTENTS=$(APP_BUNDLE)/Contents
MACOS=$(CONTENTS)/MacOS
RESOURCES=$(CONTENTS)/Resources

.PHONY: all build package sign clean

all: build package sign

build:
	swift build -c release

package:
	mkdir -p $(MACOS)
	mkdir -p $(RESOURCES)
	cp $(BUILD_DIR)/$(APP_NAME) $(MACOS)/
	cp Sources/spk/Info.plist $(CONTENTS)/
	cp -R Sources/spk/Resources/* $(RESOURCES)/
	cp -R $(BUILD_DIR)/$(APP_NAME)_$(APP_NAME).bundle $(RESOURCES)/
	xcrun actool --compile $(RESOURCES) --platform macosx --minimum-deployment-target 14.0 --target-device mac Assets/Assets.xcassets >/dev/null

SIGN_IDENTITY ?= Spk Local Code Signing

sign:
	@if [ -z "$$CI" ] && [ -z "$$GITHUB_ACTIONS" ]; then ./Scripts/setup-signing.sh; fi
	@if security find-identity 2>/dev/null | grep -q "$(SIGN_IDENTITY)"; then \
		echo "Signing with '$(SIGN_IDENTITY)'"; \
		codesign --force --options runtime --entitlements entitlements.plist --sign "$(SIGN_IDENTITY)" $(APP_BUNDLE); \
	else \
		echo "No '$(SIGN_IDENTITY)' identity on this machine; signing ad-hoc."; \
		codesign --force --options runtime --entitlements entitlements.plist --sign - $(APP_BUNDLE); \
	fi

clean:
	rm -rf .build $(APP_BUNDLE)

run: all
	./$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)
