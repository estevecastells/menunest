<div align="center">

<img src="app/Resources/AppIcon.png" width="128" alt="MenuNest icon"/>

<h1>MenuNest</h1>

<p><strong>Group your menu bar icons and open them below, not beside the notch.</strong><br/>
A small menu bar app for macOS that nests other apps' icons into groups. Click a group and its icons drop down in a bar under it.</p>

<a href="https://github.com/estevecastells/menunest/releases/latest/download/MenuNest-macos-arm64.zip"><img src="https://img.shields.io/badge/Download_for_Mac-Apple_Silicon-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download MenuNest for Mac (Apple Silicon)" height="44"/></a>

<p>
<a href="https://github.com/estevecastells/menunest/releases/latest"><img src="https://img.shields.io/github/v/release/estevecastells/menunest?label=latest&style=flat-square" alt="Latest release"/></a>
<img src="https://img.shields.io/badge/macOS-26%2B-555?style=flat-square&logo=apple" alt="macOS 26 or later"/>
<a href="https://github.com/estevecastells/menunest/actions/workflows/ci.yml"><img src="https://github.com/estevecastells/menunest/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT license"/></a>
</p>

**Or install in one line** (no password; checksum and signature verified):

</div>

```sh
curl -fsSL https://raw.githubusercontent.com/estevecastells/menunest/main/scripts/get.sh | bash
```

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/bar-dark.png">
    <img src="docs/images/bar-light.png" width="420" alt="A MenuNest group's bar, open below its icon: two rows of app icons, with a separator line after the third icon of the first row">
  </picture>
</p>

## Why

On a MacBook with a notch, the menu bar runs out of room quickly. macOS pushes the extra icons into an overflow (») that expands them sideways along the menu bar, right next to the camera housing, where they're hard to read and some can't be clicked at all. Menu bar managers that hide icons tend to do the same: show them again in the menu bar itself.

MenuNest keeps the menu bar short and shows the rest **below** it, in a bar of their own.

## What it does

- **Nests icons into groups.** Each group has one icon in the menu bar. The other apps' icons nested in it are hidden from the menu bar.
- **Opens a group below.** Click a group's icon and its icons drop down in a bar under it, in the order you chose. Click one and its app's menu opens, as if you had clicked it in the menu bar.
- **Separators.** Put a line between icons in a group's bar, or between items in the layout.
- **Rows.** A row break starts a new row in a group's bar, below a line, so one icon can hold several sets of icons.
- **Reorder by dragging.** The layout window shows the menu bar and every group. Drag icons between them, reorder them, add groups and pick each group's symbol.
- **New items go somewhere.** Choose a group for icons that show up for the first time, so a new app doesn't crowd the menu bar.
- **Never expands the overflow.** Opening a hidden icon lets only that one app back into the menu bar for as long as its menu is open, then hides it again.
- **Updates itself.** New releases are checked, signature-verified and installed. You can turn this off.

Tested on a 14-inch MacBook Pro (with the notch) and on an external 5K display, on macOS 27.

## Install

On an Apple silicon Mac with macOS 26 or later, run the one-line installer above. It downloads the latest release and checks its checksum and that the app is signed with MenuNest's release certificate, and also its build attestation if you have the GitHub CLI. Then it installs **MenuNest.app** into `/Applications` and opens it. It adds itself to Login Items, so it starts with your Mac.

Or [download the app](https://github.com/estevecastells/menunest/releases/latest/download/MenuNest-macos-arm64.zip), unzip it and move it to Applications. It is signed but not notarized, so the first time macOS may refuse to open it: go to **System Settings → Privacy & Security** and click **Open Anyway**.

MenuNest asks for two permissions, both in **System Settings → Privacy & Security**:

- **Accessibility**, to find other apps' menu bar icons and click them.
- **Screen & System Audio Recording**, to take pictures of their icons for the groups' bars. It only captures the menu bar. Without it, the bars show each app's icon instead.

**Uninstall:** quit MenuNest from its menu, which shows every icon again, and move the app to the Trash. From a clone of this repository, `make uninstall` does both and also removes the login item.

### Homebrew

```sh
brew tap estevecastells/tap
brew install --cask --no-quarantine estevecastells/tap/menunest
```

### From source

You need the Xcode Command Line Tools (Swift 5.10 or later).

```sh
git clone https://github.com/estevecastells/menunest.git
cd menunest
make install   # builds build/MenuNest.app, installs it into /Applications and opens it
make check     # layout, move-planning and update checks
make log       # follow ~/Library/Logs/menunest.log
```

Run it from `/Applications`, not from `build/`: macOS only keeps MenuNest's own group icons in the menu bar for the copy it has registered.

## Using it

- **Left-click a group's icon** to open its bar below. Click an icon in the bar to open that app's menu. Click elsewhere or press Escape to close the bar.
- **Right-click a group's icon** for the menu: **Edit Layout…**, **Show All Items in the Menu Bar** (until you turn it off), Open at Login, updates, the log and Quit.
- In **Edit Layout…**, drag icons from the menu bar row into a group, between groups, or back. Drag the separator chip in to add a line, or the row break chip into a group to start a new row. Right-click an item to move, forget or remove it. **Apply to Menu Bar** moves the icons that stay in the menu bar into the order shown.

The first time, MenuNest makes a group called **Hidden** with the icons macOS had already put in the overflow, and new icons go there too.

## How it works

Since macOS 26, the menu bar's status items are drawn by a system process, MenuBarAgent. MenuNest:

- reads which items it draws, and where, through the Accessibility API;
- hides apps' items with MenuBarAgent's assessment mode, the one exam apps use to keep only some apps in the menu bar. MenuNest allows every running app except the ones you nested, and every system item;
- takes each icon's picture from the menu bar window when the icon is visible, and keeps it for the bar;
- opens a hidden icon by allowing its app again, waiting until MenuBarAgent has drawn it, and clicking it. Once its menu or window closes, the app is hidden again.

When MenuNest quits or crashes, macOS ends the assessment mode and every icon comes back.

## Limitations

- **macOS 26 or later.** Assessment mode is private API. If a macOS update removes it, MenuNest says so in its layout window and stops hiding.
- **Hiding is per app.** macOS can't hide one icon of an app and keep another, so an app's icons stay together: nesting one nests all of them.
- **Icons need to be seen once.** A group's bar shows an icon's picture after MenuNest has seen it in the menu bar, or after you open it once. Until then it shows the app's icon.
- **The menu bar order.** On macOS 27 MenuNest can't write the order of the icons left in the menu bar directly. **Apply to Menu Bar** moves them with ⌘-drags, which takes over the pointer for a moment. The order inside groups is MenuNest's own and always applies.
- **Opening a hidden icon takes a second or so**, the time MenuBarAgent takes to draw it again. The pointer moves up to the icon to click it.

## More open-source macOS apps

- **[MacBrightness](https://github.com/estevecastells/macbrightness)** — External monitor brightness over DDC/CI from the menu bar and brightness keys (BetterDisplay alternative)
- **[MacDimScreen](https://github.com/estevecastells/macdimscreen)** — Warm and dim your Mac screen after sunset, including on M5 Macs (f.lux alternative)
- **[MacFanOptimizer](https://github.com/estevecastells/macfanoptimizer)** — Automatic, temperature-driven fan control for Apple Silicon MacBooks (Macs Fan Control alternative)
- **[WebcamBright](https://github.com/estevecastells/webcam-bright)** — Auto exposure for your face instead of the window behind you on USB webcams
- **[MacDetour](https://github.com/estevecastells/macdetour)** — Menu bar switch that routes only blocked IPs through your own SSH tunnel
- **[Vroom](https://github.com/estevecastells/vroom)** — Record screen, camera and mic to your own Cloudflare R2 with instant share links (Loom alternative)

Install any of these via Homebrew: `brew tap estevecastells/tap` ([homebrew-tap](https://github.com/estevecastells/homebrew-tap)).

## License

MIT. See [LICENSE](LICENSE).
