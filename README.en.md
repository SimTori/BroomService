<p align="center">
  <img src="docs/icon.png" width="128" alt="BroomService icon">
</p>

<h1 align="center">BroomService</h1>

<p align="center">
  A light, transparent Mac cleanup tool — it shows you the facts, and you always make the call.
</p>

<p align="center">
  <a href="https://github.com/SimTori/BroomService/releases/latest"><img src="https://img.shields.io/github/v/release/SimTori/BroomService?label=version" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-lightgrey?logo=apple" alt="macOS 13+">
  <img src="https://img.shields.io/badge/C%2B%2B20%20%2B%20AppKit-blue" alt="C++20 + AppKit">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT"></a>
</p>

<p align="center">
  <a href="README.md">한국어</a> · <b>English</b>
</p>

---

> [!IMPORTANT]
> **You make every decision.** Nothing is pre-selected, and the app never picks things for you as "recommended".
> It only shows facts like size, date, and source. Deleting, running, and turning off happen only for items you checked, after a confirmation.
> Deleting means **moving to the Trash**, so you can undo it until you empty the Trash, and every scan can be halted with **Stop**.

## Install

1. Download `BroomService-x.y.z.zip` from [Releases](https://github.com/SimTori/BroomService/releases/latest), unzip it, and move `BroomService.app` to your Applications folder.
2. The first time you open it, if you see "Apple could not verify…", click **Done**.
3. In **System Settings › Privacy & Security**, click **Open Anyway** next to "BroomService was blocked". You only need to do this once.

<details>
<summary>Using Terminal instead</summary>

```bash
xattr -dr com.apple.quarantine /Applications/BroomService.app
```

The app is open source and not notarized by Apple. You can also [build it yourself](#build-it-yourself).
</details>

## Features

### 🧹 Apps

- **Apps** — Lists apps in `/Applications` and `~/Applications` by size and last-used date (Spotlight). Filter with options like "Unused 90+ days" and move apps to the Trash **together with their settings and cache files**.
- **Updates** — Checks for new versions through Homebrew casks, the App Store, and Sparkle feeds. Homebrew apps update with `brew upgrade` in Terminal, App Store apps on their store page, and Sparkle apps by opening the app.
- **Leftovers** — Finds files in `~/Library` (Caches, Preferences, Containers, Application Support, and more) left by **apps that are no longer installed**. Items whose developer still has an app installed are marked.

### 🗂️ Clutter

Scans your Desktop, Documents, Downloads, Pictures, Movies, and Music folders and shows the results by tab.

| Tab | What it shows |
|:--|:--|
| Duplicates | Files with identical content (size → first/last 64 KB hash → full SHA-256). Folders copied as a whole are grouped as one item. |
| Similar Images | Bursts, edits, and resized copies found with dHash |
| Large & Old Files | 50 MB or more, filter by last use |
| Downloads | Grouped by the app that downloaded them (quarantine info) |
| Developer Tools | Caches from Xcode, Simulator, Homebrew, npm, pip, Gradle, JetBrains, VS Code and more, by tool, with whether each is recreated |

### 💽 Disk Usage

Scans your home folder, the whole startup disk, or a folder you choose with multiple threads (`getattrlistbulk`) and draws a **treemap**. Click a tile to open that folder; right-click to show it in Finder or move it to the Trash.

### ⚙️ Performance

- **Maintenance** — Free purgeable space (local snapshots), flush the DNS cache, compact Mail's index, rebuild the Spotlight index, rebuild Launch Services, clear font caches, purge. Tasks that need administrator rights run together with one password prompt.
- **Login Items** — Read and remove through System Events.
- **Background Items** — Turn LaunchAgents/Daemons off and on again with `launchctl disable`.

### 🧠 Memory

Live usage by the same measures as Activity Monitor (app memory, wired, compressed, cache), memory pressure, swap, a 2-minute graph, and the processes using the most memory. **Optimize Memory** runs `purge` after administrator authentication.

### 🕘 Cleanup History

Records items BroomService moved to the Trash, by date and source. **Show in Trash** selects them in Finder's Trash so you can use Finder's **Put Back** (⌘⌫) to return them. It also shows whether each item is still in the Trash, back in place, or emptied.

### ✨ More

| | |
|:--|:--|
| **Compare with Last Time** | The next scan shows what changed. Apps and Clutter show it per tab, like "+1.2 GB · +3 items since last scan (Dec 3)"; Disk Usage shows how much each folder grew (orange) or shrank (green). Stopped scans aren't compared. |
| **Ignore List** | Hide items you've decided to keep with **Ignore**. Files are never touched; show them again from the app menu › **Ignore List…**. |
| **Menu Bar Icon** | See free disk space and memory in use, and start any scan. You can show free space or memory next to the icon, and the app keeps running after you close the window. |
| **Checkup Reminder** | One "time for a checkup" notification every Monday or on the 1st of every month at 10 AM (off by default). It never scans or deletes anything. |
| **Update Check** | The app menu › **Check for Updates…** compares with GitHub Releases. If there's a new version it opens the release page; you install it yourself. Checking at launch is opt-in. |
| **한국어 / English** | Follows your macOS language by default; change it in the app menu › **Language**. |

## Permissions

BroomService doesn't use Full Disk Access. Instead you decide **one permission at a time** (app menu › **Permissions…**).

- Desktop Folder · Documents Folder · Downloads Folder · iCloud Drive · Other Apps' Data · System Events Control
- Choose **Allow** or **Exclude** for each. Undecided permissions are asked when a scan that needs them starts.
- Excluded locations are skipped by every scan. If you allowed one but it's off in macOS, the app tells you and can open System Settings.
- 📷 **The Photos library is never scanned** (`*.photoslibrary`, `~/Library/Photos`).
- Memory optimization and some maintenance tasks ask for the administrator password each time.

> [!NOTE]
> Why Cleanup History doesn't take items out of the Trash itself: macOS blocks apps without Full Disk Access from taking files out of the Trash (`~/.Trash`), even when they ask Finder. So the app shows them in Finder's Trash, and you put them back in Finder.

## Build it yourself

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

<details>
<summary>Code structure</summary>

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
docs/                README images
```

- App data lives in `~/Library/Application Support/BroomService/`: `history.json` (Cleanup History), `ignore.json` (Ignore List), `compare/` (Compare with Last Time).
- English text is in `resources/en.lproj/Localizable.strings`, keyed by the Korean source text.
- The repository checked for updates is `BSUpdateRepository` in `Info.plist`.
</details>

## Notes

- macOS uses spare RAM as a file cache, so low "free memory" is normal. Optimizing only makes a noticeable difference when memory pressure is high.
- Leftover detection is an estimate based on bundle IDs. "Application Support" and "Container" items in particular may hold data, so check them before cleaning up.
- After updating to a new version, macOS may ask for folder access and System Events permissions again.

<details>
<summary>Why the speakers crackle during memory optimization</summary>

`purge` syncs the whole disk cache to disk and then drops it all at once. For those few seconds the kernel is busy with memory and disk work, and the code and audio data of the playing app and `coreaudiod` are dropped from the cache and must be read back. The audio thread has to fill the next buffer within a few milliseconds; when it misses (a buffer underrun), you hear dropouts or crackling. It doesn't harm the hardware, and BroomService warns you first when audio is playing.
</details>

## License

[MIT](LICENSE)
