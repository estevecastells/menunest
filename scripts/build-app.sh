#!/bin/bash
# Builds the menu bar app with the Command Line Tools alone (no Xcode project).
#
#   scripts/build-app.sh   → build/MenuNest.app
#
# Signed with MENUNEST_SIGN_IDENTITY, else "MenuNest Release Signing" (the identity releases
# are signed with, docs/RELEASING.md), else "MenuNest Local Signing" (scripts/make-signing-cert.sh),
# else ad hoc. macOS ties the Accessibility and Screen Recording permissions to the signature: a
# stable identity keeps them across rebuilds and updates, while an ad-hoc signature changes with
# every build, so the permissions stop working and must be granted again.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

version="$(tr -d '[:space:]' < VERSION)"
app="build/MenuNest.app"

echo "==> Building (release)"
(cd app && swift build -c release --product MenuNest)
bin="$(cd app && swift build -c release --show-bin-path)"

echo "==> Assembling ${app}"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/MenuNest" "$app/Contents/MacOS/MenuNest"
cp app/Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>io.github.estevecastells.menunest</string>
  <key>CFBundleName</key><string>MenuNest</string>
  <key>CFBundleDisplayName</key><string>MenuNest</string>
  <key>CFBundleExecutable</key><string>MenuNest</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>${version}</string>
  <key>CFBundleVersion</key><string>${version}</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>LSAppNapIsDisabled</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
PLIST

identity="${MENUNEST_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity="-"
  for candidate in "MenuNest Release Signing" "MenuNest Local Signing"; do
    if security find-certificate -c "$candidate" >/dev/null 2>&1; then identity="$candidate"; break; fi
  done
fi
# Hardened runtime: other processes can't inject code to borrow the app's permissions.
codesign --force --options runtime --entitlements app/MenuNest.entitlements --sign "$identity" "$app" >/dev/null
echo "==> Done: $root/$app (signed: $identity)"
