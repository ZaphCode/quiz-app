PROJECT = QuizApp.xcodeproj
SCHEME  = QuizApp
XCB     = xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination platform=macOS
APP     = $(shell $(XCB) -showBuildSettings 2>/dev/null | awk '/ BUILT_PRODUCTS_DIR =/ {print $$3}')/QuizApp.app

open-in-xcode:
	open . -a Xcode

# Current version, e.g. "1.1.0 (2)".
version:
	@awk -F'"' '/"MARKETING_VERSION"/ {v=$$4} /"CURRENT_PROJECT_VERSION"/ {b=$$4} END {print v " (" b ")"}' $(PROJECT)/project.xcproj

build:
	$(XCB) build -quiet

# Builds, quits the running app and relaunches the new build (the one pinned in the Dock).
install: build
	-osascript -e 'tell application id "com.urquidev.QuizApp" to quit' 2>/dev/null
	@sleep 1
	open "$(APP)"

.PHONY: open-in-xcode version build install
