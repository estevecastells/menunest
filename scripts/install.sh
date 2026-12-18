#!/bin/bash
# Installs build/MenuNest.app into /Applications (or ~/Applications when /Applications isn't
# writable) and opens it. The app adds itself to Login Items the first time it runs.
#
#   scripts/install.sh             install (run scripts/build-app.sh first) and open
#   scripts/install.sh uninstall   quit and remove the app and its login item
#
# MenuNest has to run from the installed copy: macOS keeps MenuNest's own group icons in the
# menu bar only for the copy Launch Services knows, so the build folder's copy is forgotten here.
# The layout stays in the app's preferences (io.github.estevecastells.menunest) and the log in
# ~/Library/Logs/menunest.log.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
id="io.github.estevecastells.menunest"
built="$root/build/MenuNest.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

installed() {
  for dir in /Applications "$HOME/Applications"; do
    [[ -d "$dir/MenuNest.app" ]] && echo "$dir/MenuNest.app"
  done
  return 0
}

# Quit the running app the normal way, so it shows every hidden item again before it goes.
quit_app() {
  pgrep -x MenuNest >/dev/null || return 0
  osascript -e "quit app id \"$id\"" >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -x MenuNest >/dev/null || return 0; sleep 0.25; done
  pkill -x MenuNest || true
}

if [[ "${1:-}" == uninstall ]]; then
  quit_app
  while IFS= read -r app; do
    [[ -n "$app" ]] || continue
    "$app/Contents/MacOS/MenuNest" --remove-login-item || true
    rm -rf "$app"
    # A later install opens at login again, like a first install.
    defaults delete "$id" loginItemConfigured 2>/dev/null || true
    say "Removed $app"
  done < <(installed)
  exit 0
fi

[[ -d "$built" ]] || die "build the app first: scripts/build-app.sh (or make install)"

quit_app

dest="/Applications"
[[ -w "$dest" ]] || dest="$HOME/Applications"
mkdir -p "$dest"
while IFS= read -r app; do
  [[ -n "$app" && "$app" != "$dest/MenuNest.app" ]] && rm -rf "$app"
done < <(installed)
say "Installing to $dest"
rm -rf "$dest/MenuNest.app"
ditto "$built" "$dest/MenuNest.app"
"$lsregister" -u "$built" 2>/dev/null || true
"$lsregister" -f "$dest/MenuNest.app" 2>/dev/null || true
open "$dest/MenuNest.app"
say "Done. MenuNest is in the menu bar. The first time, allow Accessibility and Screen Recording when macOS asks."
