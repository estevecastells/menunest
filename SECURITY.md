# Security policy

MenuNest is a menu bar app that runs as your user, never as root. It records nothing and sends nothing about you anywhere.

Its only network access is the update check: an HTTPS request to GitHub's API for the latest release of this repository, 15 seconds after launch and then every 6 hours, and downloads from GitHub when there is an update. An update is installed only if `SHA256SUMS.sig` verifies against an Ed25519 public key built into the app and the download matches its checksum, bundle identifier and version. See [docs/RELEASING.md](docs/RELEASING.md).

## Reporting

Please report vulnerabilities privately via [GitHub security advisories](https://github.com/estevecastells/menunest/security/advisories/new), not public issues.

## What it touches

- **Accessibility**, which you grant in System Settings → Privacy & Security → Accessibility. MenuNest uses it to read where other apps' menu bar icons are and to press them when you click them in a group's bar. **Apply to Menu Bar** also moves icons with ⌘-drags.
- **Screen & System Audio Recording**, which you grant in the same place. MenuNest captures only the menu bar window, to keep pictures of the icons. The pictures stay on your Mac, in `~/Library/Caches/io.github.estevecastells.menunest/`.
- **Which apps show in the menu bar**, through MenuBarAgent's assessment mode (a private macOS API). It lasts only while MenuNest runs: quitting or a crash shows every icon again.
- **The app bundle itself**, replaced in place when an update installs.
- **A Login Items entry**, which you can turn off from the menu or in System Settings → General → Login Items.
- **Its preferences** (`io.github.estevecastells.menunest`, including the layout) and its log, `~/Library/Logs/menunest.log` (emptied above 1 MB).
