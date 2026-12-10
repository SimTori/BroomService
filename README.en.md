# BroomService — Mac cleanup tool

[한국어](README.md) | **English**

A macOS cleanup app built with a C++ core engine and a native AppKit (Objective-C++) UI.

## Features

| Screen | What it does |
|---|---|
| **Apps → Apps** | Scans apps in `/Applications` and `~/Applications` and shows their size and last-used date (Spotlight). Filters like "Unused 90+ days" help you find old apps and move them to the Trash **together with their settings and cache files**. |
| **Apps → Updates** | Checks for newer versions through Homebrew casks, the App Store (iTunes lookup), and Sparkle feeds (`SUFeedURL`). Homebrew apps update with `brew upgrade` in Terminal, App Store apps on their store page, and Sparkle apps by opening the app. |
| **Apps → Leftovers** | Finds items in `~/Library` (Caches, Preferences, Containers, Application Support, and more) named after the bundle IDs of **apps that are no longer installed**. If an app from the same developer is still installed, it's marked "Same developer's app installed". |
| **Clutter** | Scans your Desktop, Documents, Downloads, Pictures, Movies, and Music folders and shows ① **duplicate files** with identical content (size → first/last 64 KB hash → full SHA-256; folders copied as a whole are grouped as one item), ② **similar images** found with dHash (bursts, edits, resized copies), ③ **large and old files** (50 MB or more, filter by last use), ④ **downloads** by the app that downloaded them (quarantine info), and ⑤ **developer tool** caches grouped by tool (Xcode DerivedData, device support files and archives, Simulator, Homebrew, npm, Yarn, pnpm, pip, uv, Gradle, Maven, CocoaPods, Cargo, Go, JetBrains, Unity, VS Code, Cursor), including whether each is recreated after deletion. |
| **Disk Usage** | Scans your home folder, the entire startup disk, or any folder with multiple threads (`getattrlistbulk`) and draws a squarified treemap. Click a tile to open that folder; right-click to show it in Finder or move it to the Trash. |
| **Performance** | **Maintenance**: free purgeable space (local snapshots), flush the DNS cache, compact Mail's index, rebuild the Spotlight index, rebuild Launch Services, clear font caches, purge. Tasks that need administrator rights run together with one password prompt. **Login Items**: read and remove through System Events. **Background Items**: turn LaunchAgents/Daemons off and on again with `launchctl disable` (items inside app bundles are managed in System Settings). |
| **Memory** | Shows live usage by the same measures as Activity Monitor (app memory, wired, compressed, cache), memory pressure, swap, a 2-minute graph, and the processes using the most memory. "Optimize Memory" runs `purge` after administrator authentication to free inactive memory and the disk cache. |
| **Cleanup History** | Records items BroomService moved to the Trash, by date and source (Apps / Clutter / Disk Usage). Choose items still in the Trash and click **Show in Trash** to select them in Finder's Trash, then use Finder's **Put Back** (⌘⌫) to return them to their original location. It also shows whether each item is still in the Trash, back in place, or emptied. History is saved in `~/Library/Application Support/BroomService/history.json`. |
| **Ignore List** | Hides items that show up in every scan but that you want to keep (a large file you keep on purpose, an app you won't remove) with **Ignore**. Available in every tab of Apps and Clutter, and hides the item only in the tab where you ignored it. Files are never touched; show them again anytime from the app menu › **Ignore List…**. Saved in `~/Library/Application Support/BroomService/ignore.json`. |
| **Update Check** | The app menu › **Check for Updates…** compares your version with the latest GitHub release. If a newer version exists, it tells you and opens the release page; you download and install it yourself. Turn on **Check for Updates at Launch** to check once a day when the app opens (off by default). The repository is set by `BSUpdateRepository` in `Info.plist`. |
| **Language** | Korean and English. Follows your macOS language by default; choose 한국어 / English in the app menu › **Language** (takes effect after reopening). English text lives in `resources/en.lproj/Localizable.strings`, keyed by the Korean source text. |
| **Menu Bar Icon** | Click the menu bar icon to see free disk space and memory in use (with memory pressure), and to start an Apps / Clutter / Disk Usage / Performance scan right away (the window opens and you choose from the results there). You can show just the icon, or the free space or memory in use next to it. While the icon is shown, the app keeps running after you close the window; hide or show the icon from its menu or the app menu › **Show Menu Bar Icon**. |
| **Checkup Reminder** | In the app menu › **Checkup Reminder**, choose **Every Monday at 10 AM** or **On the 1st of Every Month at 10 AM** to get one "time for a checkup" notification each time (off by default). macOS delivers it, so it arrives even when the app isn't running. macOS asks to allow notifications the first time you turn it on; if they're off, the app tells you and can open System Settings. The reminder never scans or deletes anything; clicking it just opens the window. The menu shows when the next reminder is due. |
| **Compare with Last Time** | When a scan finishes, its results are saved, and the next scan shows what changed. **Apps** and **Clutter** show it per tab, like "+1.2 GB · +3 items since last scan (Dec 3)" (based on the whole scan, regardless of filters). **Disk Usage** shows, when you scan the same location again, how much each folder grew (orange) or shrank (green) in the list (1 MB or more, up to 4 levels below the location). Stopped scans are neither saved nor compared. Saved in `~/Library/Application Support/BroomService/compare/`. |

**You make every decision.** Nothing is pre-selected, and the app never picks things for you as "recommended". It only shows facts like size, date, and source. Deleting, running, and turning off happen only for items you checked yourself, and only after a confirmation dialog. Deleting means **moving to the Trash**, so until you empty the Trash you can get items back through **Cleanup History**.

Every scan can be stopped while it runs with the **Stop** button.

## Build

Requirements: macOS 13+, Xcode Command Line Tools, CMake

```bash
./build.sh          # creates build/BroomService.app
./build.sh run      # build, then run
./build.sh install  # install to /Applications
```

A command-line tool for checking the engine is built too (its output is in Korean):

```bash
build/broomservice-cli apps | leftovers | updates | memory | disk <path> | clutter | devcaches | launch
```

## Permissions

- BroomService doesn't use Full Disk Access. Instead you decide **one permission at a time** (app menu › Permissions…):
  - Desktop Folder · Documents Folder · Downloads Folder · iCloud Drive · Other Apps' Data · System Events Control
  - Choose **Allow** or **Exclude** for each. Permissions you haven't decided are asked one at a time when a scan that needs them starts (Allow / Exclude / Cancel).
  - Excluded locations are skipped by every scan (Clutter, leftover sizes, Disk Usage).
  - If you allowed a permission but it's off in macOS, the app tells you and can open the right System Settings pane.
- **The Photos library is never scanned** (`*.photoslibrary`, `~/Library/Photos`).
- Memory optimization and some maintenance tasks ask for the administrator password each time they run.
- **Automation (System Events)**: to read Performance › Login Items, click Allow in the prompt that appears on the first scan.

> Why Cleanup History doesn't take items out of the Trash itself: macOS blocks apps without Full Disk Access from taking files out of the Trash (`~/.Trash`), even when they ask Finder to do it. So the app shows the items in Finder's Trash, and you put them back in Finder.

## Structure

```
src/core/            C++20 engine (no UI dependencies)
  AppScanner         .app bundle analysis: size, last used date, embedded bundle IDs
  LeftoverScanner    installed bundle ID index → ~/Library leftover detection, per-app related files
  UpdateChecker      Homebrew / App Store / Sparkle update checks (libcurl)
  DiskScanner        parallel directory scan → DiskNode tree (small files grouped to save memory)
  Treemap            squarified treemap layout
  MemoryMonitor      host_statistics64, proc_pid_rusage
  FileWalker         parallel file listing with getattrlistbulk
  ClutterScanner     duplicates, similar images, large files, downloads
  DevCaches          developer tool cache locations and sizes
  SystemItems        launchd items, purgeable space, audio playback detection
  Json, CFUtil, Util helpers
src/app/             AppKit UI (Objective-C++), including Cleanup History, Ignore List, update check, menu bar icon, checkup reminder, scan comparison
resources/           Info.plist, app icon, en.lproj / ko.lproj strings
tools/               broomservice-cli, icon generator
```

## Notes

- macOS uses spare RAM as a file cache, so low "free memory" is normal. Optimizing only makes a noticeable difference when memory pressure is high.
- Leftover detection is an estimate based on bundle IDs. "Application Support" and "Container" items in particular may hold data, so check them before cleaning up.
- **Why the speakers crackle during memory optimization**: `purge` syncs the whole disk cache to disk and then drops it all at once. For those few seconds the kernel is busy with memory and disk work, and the code and audio data of the playing app and `coreaudiod` are dropped from the cache and must be read back. The audio thread has to fill the next buffer within a few milliseconds; when it misses (a buffer underrun), you hear dropouts or crackling. It doesn't harm the hardware, and BroomService warns you first when audio is playing.
