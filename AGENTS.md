# Agent guide

MenuNest is a small macOS menu bar app that nests other apps' menu bar icons into groups and shows a group's icons in a bar below its icon. The Swift package is in `app/`:

- `app/Sources/MenuNestKit/`: the engine, with no SwiftUI.
  - `MenuLayout.swift`: the menu bar row, the groups and their slots (items, separators and row breaks), and every edit to them. Pure logic, checked by KitChecks.
  - `MenuBarAgent.swift`: what MenuBarAgent (the process that draws status items since macOS 26) draws, and where, read through Accessibility.
  - `MenuBarHider.swift`: hides apps through MenuBarAgent's assessment-mode assertion (private, MenuBarClientCore). The assertion hides the holder's own items unless the app runs from its registered copy in /Applications.
  - `Scanner.swift`: finds apps' items (`AXExtrasMenuBar`) and matches them to what MenuBarAgent draws; the app-reported frames can be off by ~20 pt, MenuBarAgent's are the true ones.
  - `Capture.swift`: pictures of items from the "Menubar" window (ScreenCaptureKit), on a clear background; one-colour icons become template images.
  - `Arranger.swift`, `MovePlan.swift`, `Mouse.swift`: reorder the visible menu bar with ⌘-drags.
  - `PopupWatch.swift`: waits until an opened item's menu or window closes.
  - `Updater.swift`: release check, Ed25519 signature and checksum verification. `MenuNestUI/Updates.swift` downloads and installs.
  - `AX.swift`, `MenuBarItem.swift`, `Log.swift`.
- `app/Sources/MenuNestUI/`: the app model (`AppModel.swift`), the group icons (`ControlItems.swift`), the drop-down bar (`BarPanel.swift`), the layout window (`LayoutEditor.swift`), `Diagnose.swift` and `Screenshots.swift`.
- `app/Sources/MenuNest/`: the entry point, with `--scan`, `--login-item-status`, `--remove-login-item`, and for development `--diagnose [--hide <bundle id>]` and `--self-test <bundle id>`.
- `app/Sources/KitChecks/`: checks for the layout, the move planning and the picture analysis, run with `make check`.
- `app/Sources/RenderScreenshots/`: renders `docs/images/bar-*.png` from the real views (`make screenshots`).
- `scripts/build-app.sh` builds `build/MenuNest.app` (Info.plist, hardened runtime with `app/MenuNest.entitlements`). `scripts/install.sh` installs it into /Applications. The `Makefile` wraps them.
- Releases: `scripts/package-release.sh`, `scripts/sign-update.swift`, `scripts/get.sh` (the one-line installer) and `.github/workflows/release.yml`. See `docs/RELEASING.md`. Never print or commit the signing keys; they live in the login keychain and the repository secrets.

## Before you push

- `make build` must pass with no new warnings, and `make check` must pass.
- Behaviour changes need a test on a real menu bar, with MenuNest installed in /Applications (`make install`): follow `make log`. `open -n /Applications/MenuNest.app --args --diagnose` logs what the scanner and MenuBarAgent see and saves screenshots next to the log; `--self-test <bundle id>` opens that app's group and item. Say in the pull request what you checked and on which macOS.
- If the bar changes, run `make screenshots` and commit the new images.

## Rules

- Never expand macOS's menu bar overflow, and never show hidden icons in the menu bar beside the notch: hidden icons open from the bar below. Only the one app being opened comes back, and only while its menu is open.
- Quitting, crashing or turning hiding off must show every icon again. The assertion ends with the process; keep it that way.
- Leave Apple's own items (`com.apple.*`) where they are.
- No third-party dependencies: Apple frameworks only. Private API only where there is no public way, looked up at run time so a missing one turns the feature off instead of crashing.
- Code and comments in English.
