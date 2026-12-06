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

sign:
	@if [ -n "$$CI" ]; then \
		echo "CI build: signing ad-hoc (no keychain identity on the runner)"; \
		codesign --force --options runtime --entitlements entitlements.plist --sign - $(APP_BUNDLE); \
	else \
		./Scripts/setup-signing.sh; \
		codesign --force --options runtime --entitlements entitlements.plist --sign "Spk Local Code Signing" $(APP_BUNDLE); \
	fi

clean:
	rm -rf .build $(APP_BUNDLE)

run: all
	./$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)
