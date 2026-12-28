# Sift

One Mac app for finding what uses your space and removing it: caches, unused apps and their files, leftovers, duplicates, large folders and hidden files.

Scanning changes nothing. Removals go to the Trash after you confirm, and History can put them back. Quick Sweep and Full Sweep bundle the common jobs. Unused languages are tried on a temporary copy of each app first, and any app can be protected, so Sift won't clean or remove it.

Every removal passes `SafetyGuard` in `Sources/SiftCore/Removal.swift`.

- Build the app: `./scripts/build-app.sh`, which creates `dist/Sift.app`
- Run the checks: `swift run SiftChecks`
- Print results in the terminal: `dist/Sift.app/Contents/MacOS/Sift --report` (add `--limited` to skip protected folders)

Without Full Disk Access, Sift skips protected folders and says so. The app is signed locally, so
macOS may ask you to turn on Full Disk Access again after a rebuild.

## Finding your way

Home shows the disk as 500 grains, in groups that never count the same bytes twice. Click a group to open its page, and its grains follow into the heading. Everything else is in three places: Clear, Look and Tune. History is behind the clock button.

Clean Up, Leftovers and Duplicates can also be gone through one at a time (Command-D). Keep and Let go only record a choice. Nothing moves until the usual review is confirmed.

- `Sources/SiftField`: the arithmetic behind the grains and the one-at-a-time choices, with no interface, so the checks cover it
- `Field.swift`: draws and moves the grains. The drop into the Trash is only shown for files that really moved.
- `Deck.swift`: one at a time
- `Grains.swift`: ticks, switches, shares and the Live Monitor charts
- `Shell.swift`: the window, Home, the lists of pages and each page's heading
- `FindBox.swift`: the search box (Command-K). It opens pages, settings and jobs, and never runs them.
- `Views.swift`: the shared list. Selecting rows brings up one bar with the total, any warnings and the actions.
- `Theme.swift`: colours, type and buttons

## Signing

`scripts/build-app.sh` signs with the "Sift Local Signing" key in the login keychain, so macOS keeps Full Disk Access across updates. Without that key it still builds, but the access resets each time. To undo it, delete "Sift Local Signing" in Keychain Access.

## Safety labels

`Explanations.swift` decides the label beside each file, and `SafetyGuard` decides what may be removed. Both take their list of macOS folders from `SystemFolders.swift`.

## Settings, Maintenance, Homebrew and Live Monitor

- **Private data** (`PrivateData.swift`): history, cookies, backups and similar are never selected by default. `Exceptions.swift` lists the only protected paths they may touch.
- **Maintenance** (`Maintenance.swift`): the "Clean system files" jobs delete for good. Jobs that need a password run a fixed script through macOS's own password window.
- **Mac Settings** (`Tweaks.swift`): Sift stores each setting's earlier value before changing it, so Undo restores it exactly.
- **Homebrew** (`Homebrew.swift`): everything goes through `brew`. Uninstalling there skips the Trash.
- **Live Monitor** (`Monitor.swift`): measures every 2 seconds, only while its page is open.

## Protections, login picture, disks and sensors

- **Protections** (`Extras.swift`): the firewall and Gatekeeper switches read macOS's answer back after each change, and turning one off asks first.
- **Login picture**: Sift saves the current picture, then locks its own so macOS doesn't replace it. Put Back reverses both.
- **Firefox history**: edits `places.sqlite` and keeps every bookmarked page. A copy goes to the Trash first.
- **Temperatures**: read through private IOKit calls, looked up at run time. If Apple removes them, the card disappears.
- **Older switches**: names not found in macOS 27, so they may do nothing.
