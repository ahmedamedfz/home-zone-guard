APP_NAME := HomeZoneGuard.app
BIN_PATH := $(APP_NAME)/Contents/MacOS/home-zone-guard
PLIST_LABEL := com.ahmadfariz.home-zone-guard
PLIST_DEST := $(HOME)/Library/LaunchAgents/$(PLIST_LABEL).plist
CLI_LINK := /opt/homebrew/bin/home-zone-guard

.PHONY: build install uninstall restart clean

build:
	@mkdir -p $(APP_NAME)/Contents/MacOS bin
	swiftc -O \
		-framework Cocoa \
		-framework SwiftUI \
		-framework Combine \
		-framework IOKit \
		-framework SystemConfiguration \
		-framework CoreGraphics \
		Sources/main.swift -o $(BIN_PATH)
	@ln -sf "$(CURDIR)/$(BIN_PATH)" "$(CURDIR)/bin/home-zone-guard"

install: build
	@ln -sf "$(CURDIR)/$(BIN_PATH)" "$(CLI_LINK)" 2>/dev/null || true
	@mkdir -p "$(HOME)/Library/LaunchAgents"
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0">' \
		'<dict>' \
		'    <key>Label</key>' \
		'    <string>$(PLIST_LABEL)</string>' \
		'    <key>ProgramArguments</key>' \
		'    <array>' \
		'        <string>$(CURDIR)/$(BIN_PATH)</string>' \
		'        <string>menubar</string>' \
		'    </array>' \
		'    <key>RunAtLoad</key>' \
		'    <true/>' \
		'    <key>KeepAlive</key>' \
		'    <true/>' \
		'    <key>StandardOutPath</key>' \
		'    <string>$(HOME)/Library/Logs/home-zone-guard.log</string>' \
		'    <key>StandardErrorPath</key>' \
		'    <string>$(HOME)/Library/Logs/home-zone-guard.log</string>' \
		'    <key>ProcessType</key>' \
		'    <string>Interactive</string>' \
		'</dict>' \
		'</plist>' > "$(PLIST_DEST)"
	@launchctl bootout gui/$$(id -u)/$(PLIST_LABEL) 2>/dev/null || true
	@launchctl bootstrap gui/$$(id -u) "$(PLIST_DEST)"
	@echo "Installed and started Home Zone Guard."
	@echo "Run 'home-zone-guard router add-current' to register your home router."

restart:
	@launchctl kickstart -k gui/$$(id -u)/$(PLIST_LABEL)

uninstall:
	@launchctl bootout gui/$$(id -u)/$(PLIST_LABEL) 2>/dev/null || true
	@rm -f "$(PLIST_DEST)" "$(CLI_LINK)"
	@echo "Uninstalled Home Zone Guard."

clean:
	@rm -rf bin $(APP_NAME)/Contents/MacOS
