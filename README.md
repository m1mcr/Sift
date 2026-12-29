# Sift

One Mac app for finding what uses your space and removing it: caches, unused apps and their files, leftovers, duplicates, large folders and hidden files.

Scanning changes nothing. Removals go to the Trash after you confirm, and History can put them back. Quick Sweep and Full Sweep bundle the common jobs. Unused languages are tried on a temporary copy of each app first, and any app can be protected, so Sift won't clean or remove it.

Every removal passes `SafetyGuard` in `Sources/SiftCore/Removal.swift`.

- Build the app: `./scripts/build-app.sh`, which creates `dist.noindex/Sift.app`. Spotlight skips a folder with that ending, so only the installed copy shows up in a search
- Run the checks: `swift run SiftChecks`
- Measure speed and power use: `./scripts/measure.sh` (add a number of idle seconds). It runs a separate test copy with made-up data in an empty home folder, and needs its window in view
- Print results in the terminal: `dist.noindex/Sift.app/Contents/MacOS/Sift --report` (add `--limited` to skip protected folders)

Without Full Disk Access, Sift skips protected folders and says so. The app is signed locally, so
macOS may ask you to turn on Full Disk Access again after a rebuild.

## Finding your way

Sift opens on what it found last time, with its date, and then looks again quietly. Saved results are only for looking at: every review waits for a new scan of the real files. They stay on this Mac, in `~/Library/Application Support/Sift`, readable only by your account. History > Saved Results clears them or stops them being kept.

Home asks three things: what can go, what grew, and whether you need more space. Below them your disk is a list of rows drawn in grains, each bar to the same scale. Open a row to go in, or press Map (or pinch) and the same grains become a landscape you can scroll and pinch through. The arrow keys work in both. The scale of one grain is stated. Shift-drag on the map gathers things into your hand.

Choose What Goes (Command-E) is a sieve you set by size, age, label and kind. What falls through is only a proposal, and nothing moves until the usual review is confirmed. macOS and locked items never pass, an unknown age is held, and anything you keep by hand stays even when an app that passes would have taken it along.

Command-L switches to the plain view: the same features as lists. It is the default with VoiceOver, and on a Mac without Metal.

Everything else is in three places: Clear, Look and Tune. History is behind the clock button.

Clean Up, Leftovers and Duplicates can also be gone through one at a time (Command-D). Keep and Let go only record a choice. Nothing moves until the usual review is confirmed.

## New in 9.0

- **What Grew** compares any two days Sift has saved, by app and kind. It only compares like with like, and says when a day is missing.
- **Free up an amount**: pull the level or type a figure. Things that rebuild themselves go in first, then old installers, and app data only if you allow it. Your own files, locked and macOS items are never added. It says when the amount can't be reached safely.
- **System Data** explains what macOS counts there, what can be cleared and what macOS looks after. Old "Install macOS" apps can be removed only if they are signed by Apple, not running and not waiting to update.
- **Low space warning** is off until you turn it on. macOS starts Sift for a moment every three hours to check, and nothing stays running.
- **iCloud Copies** removes only the copy on this Mac of files already in iCloud. Opening one again needs the internet.
- **Similar Photos** compares pictures in a folder you pick, on this Mac. It doesn't open Photos libraries, ticks nothing for you, and always keeps at least one of each group.

"Is This Safe?" (Command-J) puts a question about what you chose to Claude, Gemini, ChatGPT or a web search, in your own browser. You see the exact text first and can change it. Sift sends nothing itself, leaves out your account name, never includes what is inside a file, and leaves out the names of your own files unless you add them. Gemini can't be opened with a question filled in, so there you paste it.

- `Sources/SiftField`: the arithmetic behind the grains and the one-at-a-time choices, with no interface, so the checks cover it
- `Mesh.swift`, `World.swift` and `Surface.swift` in `SiftField`: what may pass, and where every place sits
- `Question.swift` in `SiftField`: the text and links behind "Is This Safe?", and what is left out of them
- `Saved.swift` in `SiftCore`: the last scan, kept whole or not at all
- `Stage.swift`: draws the grains with Metal on a thread of its own. The shader is compiled when the app opens, so the Command Line Tools are enough to build it. It draws nothing once things are still or out of sight.
- `Letters.swift`: names on the grains, and figures made of them
- `StageView.swift`: joins the drawing to the window, the pointer and the trackpad
- `World.swift` and `WorldHome.swift`: moving through the disk, picking things up, and the sieve
- `Fresh.swift`: opening to the last results, looking again, and what changed
- `Ask.swift`: the sheet that shows the question
- `Home.swift` and `Rows.swift`: the three questions, and the rows made of grains
- `Slots.swift`: where on a page the grains go. `Landing.swift`: the drop into the Trash, only shown for files that really moved.
- `Grew.swift`, `SystemDataPage.swift`, `SpaceWatch.swift`, `CloudPage.swift` and `SimilarPage.swift`: the features above. Their rules are in `SiftCore` and `SiftField`.
- `Deck.swift`: one at a time
- `Grains.swift`: ticks, switches, shares and the Live Monitor charts
- `Shell.swift`: the window, the lists of pages and each page's heading
- `FindBox.swift`: the search box (Command-K). It opens pages, settings and jobs, and never runs them.
- `Views.swift`: the shared list. Selecting rows brings up one bar with the total, any warnings and the actions.
- `Theme.swift`: colours, type and buttons

## Signing

`scripts/build-app.sh` signs with the "Sift Local Signing" key in the login keychain, so macOS keeps Full Disk Access across updates. Without that key it still builds, but the access resets each time. To undo it, delete "Sift Local Signing" in Keychain Access.

## Safety labels

`Explanations.swift` decides the label beside each file, and `SafetyGuard` decides what may be removed. Both take their list of macOS folders from `SystemFolders.swift`.

## Settings, Maintenance, Homebrew and Live Monitor

- **Private data** (`PrivateData.swift`): history, cookies, backups and similar are never selected by default. `Exceptions.swift` lists the only protected paths they may touch.
- **Maintenance** (`Maintenance.swift`): most jobs run one at a time. Jobs that need a password run a fixed script through macOS's own password window.
- **Clean system files** (`SystemClean.swift`): these delete for good. Any number can be chosen and confirmed together. Those that need a password share one window and one fixed script, one failure doesn't stop the rest, and each job says what it removed, going by counts taken before and after.
- **Mac Settings** (`Tweaks.swift`): Sift stores each setting's earlier value before changing it, so Undo restores it exactly.
- **Homebrew** (`Homebrew.swift`): everything goes through `brew`. Uninstalling there skips the Trash.
- **Live Monitor** (`Monitor.swift`): measures every 2 seconds, only while its page is open.

## Protections, login picture, disks and sensors

- **Protections** (`Extras.swift`): the firewall and Gatekeeper switches read macOS's answer back after each change, and turning one off asks first.
- **Login picture**: Sift saves the current picture, then locks its own so macOS doesn't replace it. Put Back reverses both.
- **Firefox history**: edits `places.sqlite` and keeps every bookmarked page. A copy goes to the Trash first.
- **Temperatures**: read through private IOKit calls, looked up at run time. If Apple removes them, the card disappears.
- **Older switches**: names not found in macOS 27, so they may do nothing.
