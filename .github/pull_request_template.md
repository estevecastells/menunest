## What and why

<!-- What does this change, and what problem does it solve? Link the issue. -->

## How it was tested

<!-- Mac (notch or not), macOS version, the icons in the menu bar and in groups, and the relevant lines of ~/Library/Logs/menunest.log. -->

## Checklist

- [ ] `make build` passes with no new warnings, and `make check` passes
- [ ] Layout changes are covered in `KitChecks`
- [ ] Tested with MenuNest installed in /Applications
- [ ] Hidden icons still open below, never in the menu bar beside the notch
- [ ] Quitting still shows every icon again
- [ ] No new dependencies
