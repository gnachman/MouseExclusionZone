APP      = MouseExclusionZone
BUNDLE   = $(APP).app
CONFIG   = release
BIN      = .build/$(CONFIG)/$(APP)
# A stable signing identity so the granted Accessibility permission survives
# rebuilds (TCC keys it on cert/team + bundle id, not the per-build code hash).
# Override with `make SIGN_ID=-` for ad-hoc, or another identity hash/name.
SIGN_ID ?= E7D9C9E60F185DD4E1B047875DC84DF0302B0240

.PHONY: all build app install run clean

all: app

build:
	swift build -c $(CONFIG)

app: build
	rm -rf $(BUNDLE)
	mkdir -p $(BUNDLE)/Contents/MacOS
	cp $(BIN) $(BUNDLE)/Contents/MacOS/$(APP)
	cp Resources/Info.plist $(BUNDLE)/Contents/Info.plist
	codesign --force --sign "$(SIGN_ID)" $(BUNDLE)
	@echo "Built $(BUNDLE)"

# Install to ~/Applications so Start at Login (SMAppService) has a stable path.
install: app
	mkdir -p $(HOME)/Applications
	rm -rf $(HOME)/Applications/$(BUNDLE)
	cp -R $(BUNDLE) $(HOME)/Applications/
	@echo "Installed to $(HOME)/Applications/$(BUNDLE)"

# Launch via LaunchServices so the app gets its OWN TCC identity. Running the
# binary directly from a shell makes the terminal the "responsible process",
# which is why a granted Accessibility permission appears to have no effect.
run: app
	-pkill -f $(BUNDLE)/Contents/MacOS || true
	open $(BUNDLE)

# Follow the app's log file (the reliable channel regardless of how it's launched).
logs:
	tail -f "$(HOME)/Library/Logs/$(APP).log"

clean:
	rm -rf .build $(BUNDLE)
