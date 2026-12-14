# DroidBridge macOS — M3-A: Final USB Acceptance Testing & Packaging Readiness

- **Milestone:** M3-A (Final USB Acceptance Testing & Bug Fixes)
- **Branch:** `dev/macos`
- **Base Commit:** `eb0ab13` (Prompt 12A continuation from M3-A)
- **Bundle Identifier:** `com.droidbridge.macos` (`arm64`)
- **Physical Test Device:** Infinix GT 20 Pro (`Infinix X6871`, MTP mode, USB debugging disabled)
- **USB Release Readiness:** **NOT READY** (Core navigation, Grid thumbnails, Quick Look, selection, Mac→Android drag, Copy/Paste, file management, USB reconnect, and Dark/Light themes **PASSED** user verification; Prompt 12A root-cause fixes for Android→Mac and Android→Finder drag-and-drop plus `10/10` Core & `24/24` App tests are verified, while user retest of the two drag paths and queue/progress/history remain **NOT TESTED** / pending confirmation)

---

## 1. Automated & Physical CLI Results (Executed After Final Edit)

| Check | Scope / Command | Outcome | Notes |
|---|---|---|---|
| `DroidBridgeCore` regression suite | `./macOS/DroidBridgeCore/run_tests.sh` | **PASS** | `10/10` tests in `1` suite passed (`0.007 s`) |
| `DroidBridgeApp` regression suite | `./macOS/DroidBridgeApp/run_tests.sh` | **PASS** | `24/24` tests in `2` suites passed (`0.955 s`) |
| Native ARM64 app build & sign | `./macOS/DroidBridgeApp/build_app.sh` | **PASS** | `Mach-O 64-bit executable arm64`, `com.droidbridge.macos`, `Signature=adhoc`, `Info.plist: OK` (`UTExportedTypeDeclarations` added) |
| Physical USB/MTP CLI probe | `./macOS/DroidBridgeCore/.build/debug/mtp-probe-cli probe` | **PASS** | `usb:0e8d:2008:1:2` (`Infinix X6871` / `Infinix GT 20 Pro`), `224.78 GiB` total / `111.46 GiB` free, `19` root folders + `3` root files, clean closure (`closed`) |
| Launched USB candidate | `DroidBridge.app` (`PID 23625`) | **PASS** | Running cleanly as single instance (`open`) |

Previously verified CLI physical hardware evidence reused from M1-B / M2-B without regression: USB debugging OFF verification, `100 MiB` / `0 B` / binary / spaces / Unicode / recursive folder SHA-256 round-trips (`29.05 MiB/s` up, `28.53 MiB/s` down), idle & mid-transfer physical unplug recovery, `~60 s` download-cancel recovery lifecycle, and `100/100` physical MTP image thumbnail benchmark (`0.556 s`).

---

## 2. Bugs Found & Fixed in M3-A

1. **External Finder Recursive-Folder Promise Guard ([`FinderPromiseDragSupport.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/FinderPromiseDragSupport.swift), [`AppViewModel.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/AppViewModel.swift)):**
   - **Issue:** Dragging a remote Android folder (or mixed file+folder selection) previously exported `NSFilePromiseProvider` (`UTType.folder`) alongside internal batch pasteboard data even though external Finder folder promises were not GUI-verified.
   - **Fix:** Added `RemoteInternalBatchPasteboardItem` (`NSPasteboardItem` carrying only `com.droidbridge.macos.remote-drag-batch`) and gated `RemoteFilePromiseProvider` export on `!items.isEmpty && items.allSatisfy { !$0.isDirectory }`. Also guarded `performFinderPromiseDownload` with `TransferError.unsupportedOperation` for directories. Internal DroidBridge Mac-pane folder/mixed drag-and-drop continues to work unchanged, while external Finder drops cleanly reject unsupported folder promises.
   - **Updated Test:** `"M2-D / M3-A Android-to-Finder exports file promises safely, rejects unsupported external folder promises, and preserves internal folder drag"` in [`BrowserFeaturesTests.swift`](../DroidBridgeApp/Tests/DroidBridgeAppTests/BrowserFeaturesTests.swift).

3. **Android-to-Mac & Android-to-Finder Drag-and-Drop Root Causes & Fixes (Prompt 12A):**
   - **Root Cause 1 — Passive `mouseDragged` Lost in SwiftUI `ScrollView` + Gesture Graph ([`FinderPromiseDragSupport.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/FinderPromiseDragSupport.swift)):** `OverlayNSView.mouseDown` returned immediately instead of synchronously tracking the drag, allowing SwiftUI `HostingScrollView` / `.onTapGesture` / gesture recognizers to swallow drags while clicks still succeeded. Replaced with AppKit `window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], ...)` inside `mouseDown`, `acceptsFirstMouse(for:) = true`, coordinate-exact `super.hitTest(point)`, and cursor-centered dragging frame.
   - **Root Cause 2 — `RemoteFilePromiseProvider` Runtime `init()` Crash & Concurrent Multi-File Overwrites ([`FinderPromiseDragSupport.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/FinderPromiseDragSupport.swift)):** Calling `super.init(fileType:delegate:)` triggered Objective-C's `-[NSFilePromiseProvider initWithFileType:delegate:]` -> `[self init]` dynamic dispatch, hitting Swift's unimplemented `init()` fatal error on subclasses with non-default stored properties. Added `override init()` + `convenience init(remoteItem:batchPayloadData:delegate:)`, immediate `writingOptions` (`[]`) for `com.droidbridge.macos.remote-drag-batch`, concrete non-dynamic `fileType`, and `DispatchSemaphore` serialization on `workQueue` for multi-file Finder drops.
   - **Root Cause 3 — Internal Drop SwiftUI UTI Bridging Failure ([`FinderPromiseDragSupport.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/FinderPromiseDragSupport.swift), [`ContentView.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/ContentView.swift), [`build_app.sh`](../DroidBridgeApp/build_app.sh)):** `UTType("com.droidbridge.macos.remote-drag-batch")` returned `nil` without `UTExportedTypeDeclarations` in `Info.plist`, and SwiftUI `.onDrop(of: [.droidBridgeRemoteBatch])` dropped `NSFilePromiseProvider` custom pasteboard payloads. Declared `UTExportedTypeDeclarations` in `Info.plist` and replaced `LocalPaneDropDelegate` with AppKit `LocalRemoteDropOverlay` (`NSDraggingDestination` decoding `NSPasteboard` directly, gated by `isDraggingRemoteItems` so Mac clicks and `.onDrag` remain untouched) + `LocalFolderDropMarkerOverlay` (`bounds` + `visibleRect` matching).
   - **Root Cause 4 — Pre-Start Queue Cancel Race ([`TransferQueueService.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/TransferQueueService.swift), [`AppViewModelTests.swift`](../DroidBridgeApp/Tests/DroidBridgeAppTests/AppViewModelTests.swift)):** Cancelled items skipped in `drainQueue()` before starting native I/O did not invoke `onTransferFailure`, leaving `transferPhase` at `.cancelling`. Fixed to transition cleanly via `onTransferFailure(.cancelled(...))`.
   - **Added Tests:** `appKitDropDestinationAndFolderMarkerRouting` and `finderMultiFilePromiseSerialization` in [`BrowserFeaturesTests.swift`](../DroidBridgeApp/Tests/DroidBridgeAppTests/BrowserFeaturesTests.swift).

---

## 3. Reliability & Release-Readiness Code Audit

- **Main-thread safety:** Blocking `libmtp` C calls stay isolated on `USBMTPTransferEngine`'s dedicated serial queue (`QoS`-prioritized ahead of thumbnails); UI remains responsive during `~60 s` MediaTek native download cancellation.
- **Disconnect & stale state cleanup:** `resetRemoteStateForDisconnect()` and `recoverSession()` clear `activeSession`, `activeSessionToken`, remote clipboard entries, safe retry flags, `ThumbnailCacheService` remote entries, `TempPreviewStore` session files, selections, breadcrumbs, and storage lists.
- **Safety & UI polish checks:** Zero hardcoded `.blue` / `Color.blue` custom accents; `.tint(palette.primaryAccent)` applied on `ContentView` and `SettingsView`; zero raw `PTP_ERROR` / `LIBMTP_` / `error.localizedDescription` diagnostics exposed in `DroidBridgeApp/Sources/`.

---

## 4. Interactive GUI Acceptance Matrix (User Results + Pending Retest)

Previously verified by user interactive run in M3-A (`eb0ab13`):

| # | Area | Status |
|---|---|---|
| 1 | Mac and Android navigation (Back, Forward, Up, Home, breadcrumbs) | **PASS** |
| 2 | Grid View and actual thumbnails | **PASS** |
| 3 | Spacebar Quick Look | **PASS** |
| 4 | Multi-selection | **PASS** |
| 5 | Mac-to-Android drag and drop | **PASS** |
| 6 | Copy / Paste | **PASS** |
| 7 | Create folder, rename and confirmed deletion | **PASS** |
| 8 | USB disconnect / reconnect | **PASS** |
| 9 | Dark and Light appearance | **PASS** |

Remaining / retest items in rebuilt `DroidBridge.app` (`PID 23625`) using staged fixtures (`m2a_gui_test/`, `m2b_gui_test/`):

| # | Area | Status |
|---|---|---|
| 10 | Android-to-Mac internal drag & drop (single file, multi-file, folder, drop onto `MacReceiveDrop/` folder, List & Grid views + SHA-256 verification) | **NOT TESTED** *(failed in `eb0ab13`; fixed in Prompt 12A — pending user retest)* |
| 11 | Android-to-external-Finder / Desktop single & multi-file promise drag (+ SHA-256 verification) | **NOT TESTED** *(failed in `eb0ab13`; fixed in Prompt 12A — pending user retest)* |
| 12 | Transfer queue, progress/speed, cancellation, and `Transfers` history (`Show in Finder`, `Remove`, `Clear History`) | **NOT TESTED** |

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

- **USB Release Readiness:** **NOT READY** — Prompt 12A automated tests (`10/10` Core, `24/24` App) and physical MTP probe passed and core navigation/thumbnails/Quick Look/selection/Mac→Android drag/clipboard/file-management/reconnect/themes passed earlier, **but** retest of Android→Mac internal drag, Android→Finder file promises (+ SHA-256 verification), and transfer queue/progress/history remain **NOT TESTED** pending user execution.
- **Known Limitations:** `~60 s` MediaTek/libmtp native download cancellation timeout (with responsive UI + session recovery); external Finder folder promises intentionally unsupported until GUI-verified (files supported); bundle still links Homebrew `/opt/homebrew/...` until Prompt 13.
