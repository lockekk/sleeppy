.PHONY: all build test app run dmg icon clean

APP := build/Sleeppy.app

all: app

## Compile the package (debug).
build:
	swift build

## Run the test suite.
test:
	swift test

## Assemble build/Sleeppy.app — universal, ad-hoc signed, ready to run locally.
app:
	./scripts/build_app.sh

## Build and launch. Look for the moon in the menu bar; there is no Dock icon.
run: app
	open $(APP)

## Signed + notarized DMG. Needs a Developer ID cert and a notarytool profile;
## see the Releasing section of BUILD.md.
dmg:
	./scripts/deploy_macos.sh

## Redraw Resources/AppIcon.icns from the vector description in the script.
icon:
	swift scripts/make_icon.swift .

clean:
	rm -rf .build build
