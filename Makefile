# Kelvin — run `make help` for the targets.
#
# Signing (only needed for the virtual camera; see README › Virtual camera):
#   make install TEAM_ID=ABCDE12345 APP_ID=com.you.kelvin \
#        APP_PROFILE=~/Downloads/Kelvin.provisionprofile EXT_PROFILE=~/Downloads/Kelvin_Camera.provisionprofile

APP_ID      ?= com.willneve.kelvin
TEAM_ID     ?=
APP_PROFILE ?=
EXT_PROFILE ?=
export APP_ID TEAM_ID APP_PROFILE EXT_PROFILE SIGN_IDENTITY VERSION BUILD_NUMBER

APP := build/Kelvin.app

# Swift Testing's macros ship in a subfolder the Command Line Tools compiler doesn't search.
DEVELOPER_DIR := $(shell xcode-select -p 2>/dev/null)
ifneq (,$(findstring CommandLineTools,$(DEVELOPER_DIR)))
TEST_FLAGS := -Xswiftc -plugin-path -Xswiftc $(DEVELOPER_DIR)/usr/lib/swift/host/plugins/testing
endif

.PHONY: help app run install test screenshot icon clean

help: ## Show this help
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  \033[1mmake %-11s\033[0m %s\n", $$1, $$2}'

app: ## Build build/Kelvin.app
	@scripts/build-app.sh

run: app ## Build and open from build/ (preview and editing; the virtual camera needs `make install`)
	@open $(APP)

install: app ## Build, copy to /Applications and open (required to install the virtual camera)
	@osascript -e 'quit app "Kelvin"' 2>/dev/null || true
	@rm -rf /Applications/Kelvin.app
	@cp -R $(APP) /Applications/
	@echo "Installed /Applications/Kelvin.app"
	@open /Applications/Kelvin.app

test: ## Run the test suite
	swift test $(TEST_FLAGS)

screenshot: ## Regenerate docs/screenshot.png from demo content
	swift build --product Kelvin
	$$(swift build --show-bin-path)/Kelvin --render-ui docs/screenshot.png

icon: ## Rebuild the app icon from Packaging/AppIcon.svg (needs librsvg)
	@scripts/make-icon.sh

clean: ## Remove build products
	rm -rf .build build
