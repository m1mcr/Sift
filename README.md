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

Home shows the whole disk as grains, in groups that never count the same bytes twice. Click, scroll or pinch to travel into a group, a folder and a single file. The scale of one grain is always stated. Shift-drag gathers things into your hand.

Choose What Goes (Command-E) is a sieve you set by size, age, label and kind. What falls through is only a proposal, and nothing moves until the usual review is confirmed. macOS and locked items never pass, an unknown age is held, and anything you keep by hand stays even when an app that passes would have taken it along.

Command-L switches to the plain view: the same features as lists. It is the default with VoiceOver, and on a Mac without Metal.

Everything else is in three places: Clear, Look and Tune. History is behind the clock button.

Clean Up, Leftovers and Duplicates can also be gone through one at a time (Command-D). Keep and Let go only record a choice. Nothing moves until the usual review is confirmed.

- `Sources/SiftField`: the arithmetic behind the grains and the one-at-a-time choices, with no interface, so the checks cover it
- `Mesh.swift` and `World.swift` in `SiftField`: what may pass, and where every place sits
- `WorldView.swift`: draws the grains with Metal. The shader is compiled when the app opens, so the Command Line Tools are enough to build it. It draws nothing once things are still.
- `World.swift` and `WorldHome.swift`: moving through the disk, picking things up, and the sieve
- `Field.swift`: the grains of the plain view. The drop into the Trash is only shown for files that really moved.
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
