# DroidBridge macOS — M3-A: Final USB Acceptance Testing & Packaging Readiness

- **Milestone:** M3-A (Final USB Acceptance Testing & Bug Fixes)
- **Branch:** `dev/macos`
- **Base Commit:** `240986f`
- **Bundle Identifier:** `com.droidbridge.macos` (`arm64`)
- **Physical Test Device:** Infinix GT 20 Pro (`Infinix X6871`, MTP mode, USB debugging disabled)
- **USB Release Readiness:** **NOT READY** (Automated regression suites, M3-A reliability bug fixes, physical MTP CLI probe, and packaging dependency inspection are verified; essential interactive GUI acceptance tests remain **NOT TESTED** pending user execution)

---

## 1. Automated & Physical CLI Results (Executed After Final Edit)

| Check | Scope / Command | Outcome | Notes |
|---|---|---|---|
| `DroidBridgeCore` regression suite | `./macOS/DroidBridgeCore/run_tests.sh` | **PASS** | `10/10` tests in `1` suite passed (`0.006 s`) |
| `DroidBridgeApp` regression suite | `./macOS/DroidBridgeApp/run_tests.sh` | **PASS** | `22/22` tests in `2` suites passed (`0.868 s`) |
| Native ARM64 app build & sign | `./macOS/DroidBridgeApp/build_app.sh` | **PASS** | `Mach-O 64-bit executable arm64`, `com.droidbridge.macos`, `Signature=adhoc`, `AppIcon` bundled |
| Physical USB/MTP CLI probe | `./macOS/DroidBridgeCore/.build/debug/mtp-probe-cli probe` | **PASS** | `usb:0e8d:2008:1:2` (`Infinix X6871` / `Infinix GT 20 Pro`), `224.78 GiB` total / `111.45 GiB` free, `19` root folders + `2` root files, clean closure (`closed`) |
| Launched USB candidate | `DroidBridge.app` (`PID 22053`) | **PASS** | Running cleanly as single instance (`open`) |

Previously verified CLI physical hardware evidence reused from M1-B / M2-B without regression: USB debugging OFF verification, `100 MiB` / `0 B` / binary / spaces / Unicode / recursive folder SHA-256 round-trips (`29.05 MiB/s` up, `28.53 MiB/s` down), idle & mid-transfer physical unplug recovery, `~60 s` download-cancel recovery lifecycle, and `100/100` physical MTP image thumbnail benchmark (`0.556 s`).

---

## 2. Bugs Found & Fixed in M3-A

1. **External Finder Recursive-Folder Promise Guard ([`FinderPromiseDragSupport.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/FinderPromiseDragSupport.swift), [`AppViewModel.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/AppViewModel.swift)):**
   - **Issue:** Dragging a remote Android folder (or mixed file+folder selection) previously exported `NSFilePromiseProvider` (`UTType.folder`) alongside internal batch pasteboard data even though external Finder folder promises were not GUI-verified.
   - **Fix:** Added `RemoteInternalBatchPasteboardItem` (`NSPasteboardItem` carrying only `com.droidbridge.macos.remote-drag-batch`) and gated `RemoteFilePromiseProvider` export on `!items.isEmpty && items.allSatisfy { !$0.isDirectory }`. Also guarded `performFinderPromiseDownload` with `TransferError.unsupportedOperation` for directories. Internal DroidBridge Mac-pane folder/mixed drag-and-drop continues to work unchanged, while external Finder drops cleanly reject unsupported folder promises.
   - **Updated Test:** `"M2-D / M3-A Android-to-Finder exports file promises safely, rejects unsupported external folder promises, and preserves internal folder drag"` in [`BrowserFeaturesTests.swift`](../DroidBridgeApp/Tests/DroidBridgeAppTests/BrowserFeaturesTests.swift).

2. **Transfer Queue Cancellation & Failure State Ordering Race ([`TransferQueueService.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/TransferQueueService.swift)):**
   - **Issue:** In `drainQueue()`, disconnected/cancelled/failed paths invoked `markBatchItemFinished(...)` (resuming `await` callers) *before* `await onTransferFailure(...)` and `await onQueueIdle(...)` finished updating `AppViewModel.transferPhase`, `needsRecovery`, and `connectionStatus`. Caught by `cancellationAndRecoveryState` under parallel Swift Testing execution.
   - **Fix:** Moved `await onTransferFailure(...)` and `await onQueueIdle(...)` ahead of `markBatchItemFinished(...)` on all disconnected, cancelled, and session-break failure paths. Verified fixed across full regression run (`22/22` pass).

---

## 3. Reliability & Release-Readiness Code Audit

- **Main-thread safety:** Blocking `libmtp` C calls stay isolated on `USBMTPTransferEngine`'s dedicated serial queue (`QoS`-prioritized ahead of thumbnails); UI remains responsive during `~60 s` MediaTek native download cancellation.
- **Disconnect & stale state cleanup:** `resetRemoteStateForDisconnect()` and `recoverSession()` clear `activeSession`, `activeSessionToken`, remote clipboard entries, safe retry flags, `ThumbnailCacheService` remote entries, `TempPreviewStore` session files, selections, breadcrumbs, and storage lists.
- **Safety & UI polish checks:** Zero hardcoded `.blue` / `Color.blue` custom accents; `.tint(palette.primaryAccent)` applied on `ContentView` and `SettingsView`; zero raw `PTP_ERROR` / `LIBMTP_` / `error.localizedDescription` diagnostics exposed in `DroidBridgeApp/Sources/`.

---

## 4. Interactive GUI Acceptance Matrix (User Execution Required)

Automated GUI scripting and screenshots remain blocked by macOS TCC permissions (`Screen Recording` and `Accessibility`). Perform all steps in the running `DroidBridge.app` using staged isolated fixtures under `macOS/DroidBridgeApp/build/` and record **PASS** / **FAIL**:

| # | Area | Status |
|---|---|---|
| 1 | Automatic USB detection, unplug `Recover`, and clean reconnect without stale selection | **NOT TESTED** |
| 2 | Mac & Android browsing: Back, Forward, Up, Home, sidebar favorites/volumes, clickable breadcrumbs | **NOT TESTED** |
| 3 | List/Grid switching, PNG thumbnails (`m2b_gui_test/`), Spacebar Quick Look (`Notes_Sample.txt`, `Sunset_Card.png`), search, filters, sorting | **NOT TESTED** |
| 4 | Multi-selection (`Click`, `⌘Click`, `⇧Click`, `⌘A`), shortcuts (`⌘⇧N`, `Return`, `⌘I`, `⌘⌫`), New Folder, Rename, Get Info, Trash vs permanent confirmation | **NOT TESTED** |
| 5 | Clipboard Copy/Paste (`⌘C`/`⌘V`) Mac ↔ Android & Mac → Mac inside isolated `Documents/DroidBridge_GUI_Test` folder | **NOT TESTED** |
| 6 | Internal bidirectional drag & drop (`drag_single.txt`, `SourceBundle/`), Finder → Android drop, Android single/multi-file → Finder promise (verify folders rejected externally) | **NOT TESTED** |
| 7 | Queue & History: multi-item batch, progress/speed, active & queued cancellation, `Transfers` sheet (`Show in Finder`, `Remove`, `Clear History`), collision `.fail` protection & source preservation | **NOT TESTED** |
| 8 | GUI round-trip SHA-256 verification against baseline fixtures below | **NOT TESTED** |
| 9 | Settings (`⌘,`) persistence (`Default Mac Folder`, `Clear Caches`), Dark/Light/System switching, `AppIcon` rendering in Dock/Finder/Settings, and minimum-width resize + Dark/Light screenshots | **NOT TESTED** |

### Baseline SHA-256 Checksums for Staged Fixtures
Compare downloaded phone copies in `MacReceiveDrop/` or Finder with `shasum -a 256 <downloaded-file>`:
- `m2a_gui_test/drag_single.txt`: `45e253dcde725d1b0dbfbd9f5b3b17dae985f9e8ac544883056e4ee2fce676be`
- `m2a_gui_test/SourceBundle/multi_alpha.txt`: `441b4ececa548ac5a0bc3a3d5b96345f6cc540e3eb4161bd5bd11403fecae61d`
- `m2a_gui_test/SourceBundle/SubFolder/nested_bravo.txt`: `b5aa618a86c3fd96af3308614c7c985067a5a3e4bc99c6feab1a1bf76fcbc461`
- `m2b_gui_test/Sunset_Card.png`: `0f899629b8ed450139835848cf9d5d16978f96570719240c6ac99c88ad87122b`
- `m2b_gui_test/Forest_Sample.png`: `769f0928422fbd3ce3473e7b3b8e0f634138f5d1d4d5605a37ca5994dfe8309c`
- `m2b_gui_test/Ocean_Tile.png`: `bd3cbce92cc65bed98742746f13fcb4b29aef81b215e7faa109727cede8702f7`
- `m2b_gui_test/Berry_Preview.png`: `66173ce1904f9e955d79ce4ad48ee75a48ee9f56f985ebc10825a598ef4ea75`
- `m2b_gui_test/Notes_Sample.txt`: `dfabc5ec281aa4982df87f06fb8834b4944c369d1f049be26c28835a4b6b34a2`
- `m2b_gui_test/Unsupported_Blob.bin`: `fd4c55f0c4808b0502e8d88b84c84f80e38b4c8cd3541c5a7a328c41b924f945`

---

## 5. Standalone Packaging Readiness (Requirements for Prompt 13)

Inspected `macOS/DroidBridgeApp/build/DroidBridge.app` via `file`, `otool -L`, `codesign -dvvv`, and Homebrew package metadata:
- **Verified now:**
  - Architecture: `Mach-O 64-bit executable arm64` (`com.droidbridge.macos`).
  - Bundle metadata: `AppIcon.icns` (`CFBundleIconFile=AppIcon`), `LSApplicationCategoryType=public.app-category.utilities`.
  - Signing: ad-hoc (`codesign --force --deep --sign -`), reproducible via `./macOS/DroidBridgeApp/build_app.sh`.
- **Non-system runtime dylibs requiring bundling:**
  1. `/opt/homebrew/opt/libmtp/lib/libmtp.9.dylib` (`libmtp 1.1.23`, compat/current `14.0.0`)
  2. `/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib` (`libusb 1.0.30`, compat `6.0.0`, transitive dependency of `libmtp.9.dylib`; links only Apple system libraries)
- **Required actions before final DMG distribution (Prompt 13):**
  1. Build release binary (`swift build -c release`) instead of `debug` in bundle assembly.
  2. Vendor `libmtp.9.dylib` and `libusb-1.0.0.dylib` inside `Contents/Frameworks/` and rewrite Homebrew paths / add `@loader_path/../Frameworks` using `install_name_tool` so end users do not need Homebrew.
  3. Address deployment-target warning (`ld: warning: building for macOS-14.0, but linking with dylib '/opt/homebrew/opt/libmtp/lib/libmtp.9.dylib' which was built for newer version 26.0`) — rebuild relocatable dylibs targeting `14.0` if supporting macOS 14–15 users, or align `LSMinimumSystemVersion`.
  4. Include verbatim `LGPL-2.1-or-later` licenses (`/opt/homebrew/opt/libmtp/COPYING`, `/opt/homebrew/opt/libusb/COPYING`) and open-source notices inside the app/DMG, then re-sign bundled dylibs and `DroidBridge.app` before DMG assembly.

---

## 6. Release Readiness & Remaining Limitations

- **USB Release Readiness:** **NOT READY** — Automated (`10/10` Core, `22/22` App), physical MTP probe, and packaging audit are complete, but interactive GUI acceptance checks (`1`–`9` above) and Dark/Light screenshots remain **NOT TESTED** by the user.
- **Known Limitations:** `~60 s` MediaTek/libmtp native download cancellation timeout (with responsive UI + session recovery); external Finder folder promises intentionally unsupported until GUI-verified (files supported); bundle still links Homebrew `/opt/homebrew/...` until Prompt 13.
