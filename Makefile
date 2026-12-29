# Builds live outside ~/Documents: iCloud tags synced files with extended
# attributes, and codesign refuses to sign bundles that carry them.
CACHE := $(HOME)/Library/Caches/Hop
BUILD := $(CACHE)/build
APP   := $(CACHE)/Hop.app

# Signs with your Apple Development certificate when you have one (Xcode makes it
# when you sign in under Settings > Accounts). macOS ties Screen Recording and
# Accessibility to the signature, and this one stays the same across rebuilds, so
# they're granted once. Without one it signs ad hoc, and every build looks like a new
# app. Developer ID first (it lasts five years), then Apple Development. Override with
# `make install SIGN="Apple Development: ..."` or SIGN=-.
SIGN ?= $(or $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/"Developer ID Application/ { print $$2; exit }'),$(shell security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ { print $$2; exit }'),-)

# Every build runs with the hardened runtime, which notarization requires, so what you
# run is what gets shipped; Hop.entitlements lists what Hop needs under it.
ENTITLEMENTS := Resources/Hop.entitlements
# A secure timestamp, which notarization also requires; set for Developer ID builds.
TIMESTAMP ?=

# For builds other people download: your Developer ID Application certificate.
DEVELOPER_ID ?= $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/"Developer ID Application/ { print $$2; exit }')
# How notarytool signs in: a keychain profile saved with
# `xcrun notarytool store-credentials` (NOTARY_PROFILE=name), or an App Store Connect
# API key (NOTARY_KEY=path/to/key.p8 NOTARY_KEY_ID=… NOTARY_ISSUER=…), as CI does.
NOTARY_AUTH = $(if $(NOTARY_PROFILE),--keychain-profile "$(NOTARY_PROFILE)",--key "$(NOTARY_KEY)" --key-id "$(NOTARY_KEY_ID)" --issuer "$(NOTARY_ISSUER)")

.PHONY: test app dist deb mini mini-test mini-try notarized dmg install dev run clean

# `make mini test` is the mini PC's tests, once it's installed there.
ifneq ($(filter mini,$(MAKECMDGOALS)),)
test: mini-test
mini-test: mini
else
test:
	swift test --scratch-path $(BUILD)
endif

# Wraps the release binary in a .app bundle and signs it.
app:
	swift build -c release --scratch-path $(BUILD)
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp "$$(swift build -c release --scratch-path $(BUILD) --show-bin-path)/Hop" $(APP)/Contents/MacOS/Hop
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	@# The icon is drawn by scripts/make-icon.swift (run it again after changing the hare).
	mkdir -p $(APP)/Contents/Resources
	cp Resources/Hop.icns $(APP)/Contents/Resources/Hop.icns
	@# What the What's New windows show.
	cp CHANGELOG.md $(APP)/Contents/Resources/CHANGELOG.md
	scripts/sign.sh --force --sign "$(SIGN)" --options runtime --entitlements $(ENTITLEMENTS) $(TIMESTAMP) $(APP)
	@codesign -dvv $(APP) 2>&1 | grep -E '^(Authority|Signature)=' | head -1

# Hop.app zipped for sharing (what CI uploads and releases publish).
dist: app
	rm -f $(CACHE)/Hop.zip
	ditto -c -k --keepParent $(APP) $(CACHE)/Hop.zip

# Hop for Ubuntu (linux/), as a .deb. It's only Python, so it's built here as well as there.
deb:
	mkdir -p $(CACHE)
	sips -s format png -z 256 256 Resources/Hop.icns --out $(CACHE)/hop.png >/dev/null
	linux/build-deb.py $(VERSION) $(CACHE)/hop.png $(CACHE)

# Builds that and installs it on the mini PC over SSH, as root, which has to let this Mac's
# key in. Another computer: `make mini MINI=its-ssh-name`. Then Hop there starts, or starts
# again as the new one: from its desktop's own session, so it has to be logged in.
MINI ?= mini
DEB   = hop-launcher_$(VERSION)_all.deb
mini: deb
	scp "$(CACHE)/$(DEB)" "$(MINI):/tmp/"
	ssh "root@$(MINI)" 'dpkg -i /tmp/$(DEB)'
	@ssh "$(MINI)" 'systemctl --user show-environment | grep -q ^WAYLAND_DISPLAY= && systemd-run --user --quiet --collect -p KillMode=process /usr/bin/hop background' \
		&& echo "Hop $(VERSION) is on $(MINI), and open" || echo "Hop $(VERSION) is on $(MINI). Open it there once you're logged in"

# Tests what's installed there, and says how it's doing. `make mini test` installs it first.
mini-test:
	@linux/on-mini.py "$(MINI)" "$(VERSION)"

# The same tests on what's here, without installing it.
mini-try:
	@linux/on-mini.py "$(MINI)" checkout

# Hop.zip signed with Developer ID, notarized by Apple and stapled: it opens on any Mac
# without a warning. On a rejection, prints Apple's log of what was wrong.
notarized:
	@test -n "$(DEVELOPER_ID)" || { echo "No Developer ID Application certificate in the keychain (see README: Signed releases)."; exit 1; }
	$(MAKE) dist SIGN="$(DEVELOPER_ID)" TIMESTAMP=--timestamp
	@result=$$(xcrun notarytool submit $(CACHE)/Hop.zip $(NOTARY_AUTH) --wait --output-format json); echo "$$result"; \
	if ! echo "$$result" | grep -Eq '"status" *: *"Accepted"'; then \
		id=$$(echo "$$result" | sed -nE 's/.*"id" *: *"([^"]+)".*/\1/p'); \
		[ -n "$$id" ] && xcrun notarytool log "$$id" $(NOTARY_AUTH); \
		exit 1; \
	fi
	xcrun stapler staple $(APP)
	rm -f $(CACHE)/Hop.zip
	ditto -c -k --keepParent $(APP) $(CACHE)/Hop.zip
	spctl --assess --type execute --verbose=2 $(APP)

# Hop-<version>.dmg for downloading: the notarized Hop.app and a link to Applications to
# drag it onto, itself signed, notarized and stapled so it opens without a warning.
# Builds and notarizes the app first (Hop.zip comes out of that too, for the updater).
DMG = $(CACHE)/Hop-$(VERSION).dmg
dmg: notarized
	rm -rf $(CACHE)/dmg
	rm -f $(DMG)
	mkdir -p $(CACHE)/dmg
	ditto $(APP) $(CACHE)/dmg/Hop.app
	ln -s /Applications $(CACHE)/dmg/Applications
	hdiutil create -volname Hop -srcfolder $(CACHE)/dmg -format UDZO -quiet $(DMG)
	rm -rf $(CACHE)/dmg
	scripts/sign.sh --force --sign "$(DEVELOPER_ID)" --timestamp $(DMG)
	@result=$$(xcrun notarytool submit $(DMG) $(NOTARY_AUTH) --wait --output-format json); echo "$$result"; \
	if ! echo "$$result" | grep -Eq '"status" *: *"Accepted"'; then \
		id=$$(echo "$$result" | sed -nE 's/.*"id" *: *"([^"]+)".*/\1/p'); \
		[ -n "$$id" ] && xcrun notarytool log "$$id" $(NOTARY_AUTH); \
		exit 1; \
	fi
	xcrun stapler staple $(DMG)
	spctl --assess --type open --context context:primary-signature --verbose=2 $(DMG)

# Replaces ~/Applications/Hop.app and starts it.
install: app
	@$(QUIT)
	rm -rf $(HOME)/Applications/Hop.app
	mkdir -p $(HOME)/Applications
	ditto $(APP) $(HOME)/Applications/Hop.app
	open $(HOME)/Applications/Hop.app

# Quits Hop and waits till it's gone (5 seconds at most): opening it while the old one is
# still closing fails with error -600.
QUIT = pkill -x Hop || true; for i in $$(seq 50); do pgrep -x Hop >/dev/null || break; sleep 0.1; done; sleep 0.3

# Hop Dev: this checkout as its own app (~/Applications/HopDev.app), to try changes
# before they ship. Its own bundle identifier, so its settings and permissions are
# separate from Hop's (it starts from a copy of Hop's settings the first time), and the
# updater leaves it alone. It shares Hop's files in Application Support. Hop and Hop
# Dev both want the same shortcuts, so this quits Hop; `make install` swaps back.
DEV_ID  := com.masonkimball.Hop.dev
DEV     := $(CACHE)/HopDev.app
VERSION := $(shell plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
COMMIT  := $(shell git rev-parse --short HEAD)$(shell git diff --quiet HEAD -- || echo +)
dev: app
	rm -rf $(DEV)
	ditto $(APP) $(DEV)
	plutil -replace CFBundleIdentifier -string $(DEV_ID) $(DEV)/Contents/Info.plist
	plutil -replace CFBundleName -string "Hop Dev" $(DEV)/Contents/Info.plist
	plutil -replace CFBundleDisplayName -string "Hop Dev" $(DEV)/Contents/Info.plist
	plutil -replace CFBundleShortVersionString -string "$(VERSION)-dev" $(DEV)/Contents/Info.plist
	plutil -replace CFBundleVersion -string "$(COMMIT)" $(DEV)/Contents/Info.plist
	@# The purple icon, under the same name the Info.plist asks for.
	cp Resources/HopDev.icns $(DEV)/Contents/Resources/Hop.icns
	@# hop:// links stay with Hop.
	plutil -remove CFBundleURLTypes $(DEV)/Contents/Info.plist
	codesign --force --sign "$(SIGN)" --options runtime --entitlements $(ENTITLEMENTS) $(DEV)
	@defaults read $(DEV_ID) >/dev/null 2>&1 || { defaults export com.masonkimball.Hop - | defaults import $(DEV_ID) - && echo "Hop Dev starts with a copy of Hop's settings."; }
	@$(QUIT)
	rm -rf $(HOME)/Applications/HopDev.app
	ditto $(DEV) $(HOME)/Applications/HopDev.app
	open $(HOME)/Applications/HopDev.app

# Runs the built app without installing it.
run: app
	@$(QUIT)
	open $(APP)

clean:
	rm -rf $(CACHE)
