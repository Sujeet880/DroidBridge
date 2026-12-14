# DroidBridge macOS — M2-E: Production UI Polish, Settings & App Icon Validation

- **Milestone:** M2-E (Production UI Polish, Settings & App Icon)
- **Branch:** `dev/macos`
- **Base Checkpoint:** `41e0437`
- **Bundle Identifier:** `com.droidbridge.macos`
- **Target Device:** Infinix GT 20 Pro (`X6871`, MTP mode, USB debugging disabled)
- **Validation Status:** **PARTIAL** (Automated suites, native ARM64 bundle/icon integration, physical USB/MTP probe, and app launch passed; consolidated interactive GUI acceptance checklist remains **PENDING** user execution due to terminal TCC Screen Recording / Accessibility restrictions)

---

## 1. Summary of Completed Work

### A. Native Application Icon (`AppIcon.icns`)
- Implemented reproducible CoreGraphics generator [`macOS/DroidBridgeApp/Resources/generate_app_icon.swift`](../DroidBridgeApp/Resources/generate_app_icon.swift).
- Design: Warm charcoal squircle (`#191B18`) with subtle `#393D34` hairline border, Mac/Phone pillars (`#282B24` / `#C2CB9C`), and bidirectional `#C2CB9C` / `#EEEBDD` bridge spans — minimal, readable across small sizes, zero text, zero gradients, and zero third-party logos.
- Generated [`macOS/DroidBridgeApp/Resources/AppIcon.icns`](../DroidBridgeApp/Resources/AppIcon.icns) (`142,126` bytes, `ic12`, `10` icon representations up to `512x512@2x`) using `/usr/bin/iconutil`.
- Updated [`macOS/DroidBridgeApp/build_app.sh`](../DroidBridgeApp/build_app.sh) to auto-generate if absent, bundle `Contents/Resources/AppIcon.icns`, and declare `<key>CFBundleIconFile</key><string>AppIcon</string>` in `Info.plist`.
- Updated [`DroidBridgeApp.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/DroidBridgeApp.swift) to load `AppIcon.icns` into `NSApplication.shared.applicationIconImage` at launch.

### B. Functional Settings Window (`SettingsView.swift`)
- Refined [`SettingsView.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/SettingsView.swift) (`470 pt` width) with four clean, functional-only sections using centralized `DroidBridgeTheme` tokens:
  1. **Appearance:** `Dark` (flagship default), `Light`, and `System`.
  2. **File Browser:** Default Mac startup folder picker/reset (`BrowserPreferencesKeys.defaultLocalDirectoryPath` -> defaults to Home), independent Mac/Phone default view mode (`List` / `Grid`), and Grid thumbnail size (`Small` / `Medium` / `Large`).
  3. **Storage & History:** Live combined thumbnail & temporary preview cache disk usage readout (`cacheUsageSummary()`), `Clear Caches`, and `Clear History`.
  4. **About DroidBridge:** Bundled `AppIcon` preview and application version readout (`applicationVersionSummary`).
- Zero Wi-Fi placeholders, zero developer diagnostics, and zero unimplemented settings exposed.

### C. Production UI Polish & Reliability
- [`ContentView.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/ContentView.swift):
  - Removed redundant Mac toolbar `Choose…` button (preserving sidebar `Go to Folder…` and inline TCC permission picker).
  - Prevented action-button wrapping at minimum `960 pt` window width via `.lineLimit(1)` and `.fixedSize(horizontal: true, vertical: false)`, shortened `Recover Connection` to `Recover`, adjusted `LocalMacPane` `minWidth` (`490` with sidebar / `350` collapsed), added search-field `.accessibilityLabel("Search current folder")`, and eliminated duplicate `Transfers` link next to `lastCompletedNotice` in `TransferFooterBar`.
- [`TransferQueueService.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/TransferQueueService.swift):
  - Hardened cancellation against queued-to-active handoff timing by storing per-item `TransferCancellationToken`, propagating `cancelActive()` to the head pending item when called before `drainQueue()` transitions it active, and checking `token.isCancelled` on entry to `drainQueue()`.
- [`AppViewModel.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/AppViewModel.swift) & [`BrowserViewModels.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/BrowserViewModels.swift):
  - Persisted default Mac startup folder and added synchronous cache accounting/cleanup helpers.

---

## 2. Automated Tests, Build, Bundle & Physical Hardware Verification

Executed after all code edits:

| Check | Command | Result |
|---|---|---|
| Core Swift package tests | `./macOS/DroidBridgeCore/run_tests.sh` | **PASS** — `10/10` tests in `1` suite passed (`0.007 s`) |
| App Swift package tests | `./macOS/DroidBridgeApp/run_tests.sh` | **PASS** — `22/22` tests in `2` suites passed (`0.878 s`) |
| Native ARM64 app build & bundle | `./macOS/DroidBridgeApp/build_app.sh` | **PASS** — `Mach-O 64-bit executable arm64`, `Identifier=com.droidbridge.macos`, `Signature=adhoc` |
| Bundle icon & launch check | `Info.plist` + `NSWorkspace` + running process | **PASS** — `ICNS in bundle: true`, `CFBundleIconFile: AppIcon`, `Workspace icon reps: 32`, `Running instances: 1` |
| Physical Android USB/MTP probe | `./macOS/DroidBridgeCore/.build/debug/mtp-probe-cli probe` | **PASS** — `usb:0e8d:2008:1:1` (`Infinix GT 20 Pro` / `Infinix X6871`), `224.78 GiB` total / `111.40 GiB` free, `19` root folders + `2` root files, clean closure (`closed`) |

---

## 3. Staged Isolated GUI Test Fixtures

Located outside Git under `macOS/DroidBridgeApp/build/`:
- `m2b_gui_test/`: `Sunset_Card.png`, `Forest_Sample.png`, `Ocean_Tile.png`, `Berry_Preview.png`, `Notes_Sample.txt`, `Unsupported_Blob.bin`
- `m2a_gui_test/`: `drag_single.txt`, `SourceBundle/multi_alpha.txt`, `SourceBundle/SubFolder/nested_bravo.txt`, `MacReceiveDrop/`

---

## 4. Consolidated User Acceptance Checklist (**PENDING**)

Run in the launched `DroidBridge.app` using the staged fixtures above (create a temporary isolated folder such as `Documents/DroidBridge_GUI_Test` on the phone first):

1. **App Icon & Window Resize:** Confirm the charcoal/sage bridge icon appears in Dock, Finder, and Cmd-Tab; resize the window down to minimum width and confirm toolbar buttons, breadcrumbs, and footer remain single-line and unclipped.
2. **Navigation & Browsing:** Browse Mac sidebar favorites (`Home`, `Desktop`, `Downloads`, mounted volumes), navigate `m2b_gui_test/` and phone folders using `Back`, `Forward`, `Up`, `Home`, and clickable breadcrumbs.
3. **List / Grid, Thumbnails, Quick Look & Filters:** Switch both panes between List and Grid, confirm image thumbnails load (`Sunset_Card.png`, etc.), press `Space` to preview text/image (`Notes_Sample.txt`, `Sunset_Card.png`) and test search + type filter + sort order.
4. **Selection, File Management & Clipboard:** Test single click, `⌘`-click, `⇧`-click, and `⌘A`; create folder (`⌘⇧N`), rename (`Return`), copy/paste (`⌘C` / `⌘V`) across panes and within Mac, and delete with Trash/permanent confirmation (`⌘⌫`).
5. **Drag & Drop + External Finder Promises:** Drag `drag_single.txt` and `SourceBundle/` from Mac to phone, drag a file from phone to `MacReceiveDrop/` inside the Mac pane, and drag a phone file out onto an external Finder window (verifying copy preservation and downloaded contents).
6. **Transfer Queue, History & Recovery:** Queue multiple files + folders, cancel one queued item and one active transfer, verify `Transfers` tab history (`Show in Finder`, `Remove`, `Clear History`), and unplug/replug the USB cable to verify disconnect detection and `Recover`.
7. **Settings & Dark/Light Screenshots:** Open Settings (`⌘,`), test Appearance (`Dark`, `Light`, `System`), change Default Mac Folder, check `Clear Caches`, and capture **Dark** and **Light** screenshots for review.

---

## 5. Known Limitations

- **MTP Download Cancellation Hardware Timeout (~60 s):** Remains as documented in M1-B (`ptp_usb_control_cancel_request` on MediaTek Android USB stacks); asynchronous cancellation & session recovery protect UI responsiveness.
- **External Finder Drag:** `NSFilePromiseProvider` supports single and multi-file promises; recursive folder promises to external Finder are scoped out / remain documented.
- **GUI Verification:** Terminal sessions lack Screen Recording and Accessibility TCC authorization, so all interactive GUI items above and Dark/Light screenshots remain **PENDING** user execution.
