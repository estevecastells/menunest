# Contributing

Thanks for helping. MenuNest moves and hides other apps' menu bar icons, so changes need to be tried on a real menu bar, not only built.

## Before you open a pull request

- For bigger changes, such as another way to hide or open items, or new files, open an issue first so we can agree on the approach.
- `make build` passes with no new warnings, and `make check` passes.
- You tested the change with MenuNest installed in /Applications (`make install`), and the pull request says how: your Mac, whether it has a notch, the macOS version, how many icons were in the menu bar and in groups, and the relevant lines of `~/Library/Logs/menunest.log`. `open -n /Applications/MenuNest.app --args --diagnose` adds what the scanner and MenuBarAgent see.
- No new dependencies.

## Code style

Match the surrounding code. Swift follows the standard Swift API guidelines. Comments explain why, in English. Layout logic goes in `MenuLayout.swift`, where `make check` can cover it without touching the menu bar.
