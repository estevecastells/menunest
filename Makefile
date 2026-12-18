.PHONY: build check install uninstall log screenshots icon clean help

build:        ## Build build/MenuNest.app
	scripts/build-app.sh

check:        ## Layout, move-planning and update checks (touch no menu bar)
	cd app && swift run -c debug KitChecks

install: build ## Install the app into /Applications and open it (run it from there, not from build/)
	scripts/install.sh

uninstall:    ## Quit and remove the app and its login item
	scripts/install.sh uninstall

log:          ## Follow the log
	tail -f ~/Library/Logs/menunest.log

screenshots:  ## Render the README's bar images from the real views
	cd app && swift run -c debug RenderScreenshots ../docs/images

icon:         ## Redraw the app icon
	mkdir -p build && swiftc -o build/make-icon scripts/make-icon.swift && build/make-icon app/Resources/AppIcon.icns

clean:
	rm -rf build app/.build

help:
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-13s %s\n", $$1, $$2}'
