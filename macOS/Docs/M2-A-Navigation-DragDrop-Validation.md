# DroidBridge macOS — M2-A: Finder-Like Navigation, Mac Access & Bidirectional Drag and Drop

- **Milestone:** M2-A — Finder-Like Navigation, Mac File Access & Bidirectional Drag and Drop
- **Date:** 2026-12-13
- **Branch:** `dev/macos`
- **Bundle Identifier:** `com.droidbridge.macos` (`arm64`, ad-hoc signed)
- **Status:** **IMPLEMENTED & AUTOMATED-VERIFIED (PARTIAL — Interactive GUI Navigation & Live Drag-and-Drop Hardware Verification PENDING User Execution)**

---

## 1. Implemented Architecture (`macOS/DroidBridgeApp/`)

All M2-A capabilities build directly on `DroidBridgeCore` (`USBMTPTransferEngine`, `uploadFile`, `downloadFile`, `uploadDirectory`, `downloadDirectory`) and `DroidBridgeTheme` v1.0 without duplicating MTP transport logic or introducing Wi-Fi dependencies:

- [NavigationModels.swift](../DroidBridgeApp/Sources/DroidBridgeApp/NavigationModels.swift)
  - `FocusedPane` (`.mac`, `.android`)
  - `NavigationHistory<Location>` (`backStack`, `forwardStack`, obsolete forward clearing on new navigation, `reset(to:)`)
  - `RemoteLocation`, `LocalBreadcrumbSegment`, `RemoteBreadcrumbSegment`
  - `PaneSelectionModel<ID>` (single click, Command toggle, Shift range selection, Select All, item-list reconciliation)
- [LocalBrowserService.swift](../DroidBridgeApp/Sources/DroidBridgeApp/LocalBrowserService.swift)
  - Defaults to Mac Home directory on launch (`defaultDirectory()`) without requiring a manual folder picker.
  - `favoriteLocations()` (`Home`, `Desktop`, `Documents`, `Downloads`, `Pictures`, `Movies`, `Music` when present).
  - `mountedVolumeLocations()` dynamically enumerating `mountedVolumeURLs(includingResourceValuesForKeys:options: [.skipHiddenVolumes])`, filtering out `/System/` and `/private/` pseudo-volumes without hardcoding startup disk names.
  - `breadcrumbSegments(for:homeDirectory:)` and `isPermissionError(_:)` for macOS TCC notices.
- [DragDropPayloads.swift](../DroidBridgeApp/Sources/DroidBridgeApp/DragDropPayloads.swift)
  - `UTType.droidBridgeLocalBatch` (`com.droidbridge.macos.local-drag-batch`) & `UTType.droidBridgeRemoteBatch` (`com.droidbridge.macos.remote-drag-batch`).
  - `RemoteDragBatchPayload` bound to `sessionToken`, `deviceID`, and `storageID` so stale drags after disconnect/recovery are rejected (`DragDropValidator.validateRemotePayload`).
  - `DragDropValidator.extractAccessibleLocalURLs` canonicalizing paths and checking readability.
  - `DropDeduplicator` rejecting duplicate rapid SwiftUI drop callbacks.
- [AppViewModel.swift](../DroidBridgeApp/Sources/DroidBridgeApp/AppViewModel.swift)
  - Independent `localHistory` and `remoteHistory`, both guarded by monotonic navigation generation counters (`localNavigationGeneration`, `remoteNavigationGeneration`) to discard stale async directory listings.
  - Remote navigation history resets safely on storage switch, disconnect, and `recoverSession()`.
  - Sequential batch upload (`uploadLocalURLs`) and download (`downloadRemoteItems`) handling single files, multi-selections, and recursive folders with `.fail` collision policy (copy-only; originals never deleted).
- [ContentView.swift](../DroidBridgeApp/Sources/DroidBridgeApp/ContentView.swift) & [DroidBridgeApp.swift](../DroidBridgeApp/Sources/DroidBridgeApp/DroidBridgeApp.swift)
  - Collapsible Mac Favorites & Locations sidebar (`~158 pt`, `#131512` `navigationSurface`) plus optional `Choose Folder…` / `Go to Folder…` fallback for TCC-protected folders.
  - Consistent per-pane navigation toolbars (`chevron.left`, `chevron.right`, `arrow.up`, `house`, `arrow.clockwise`) with tooltips, accessibility labels, selection count pills, and focused-pane accent indicator.
  - Clickable horizontal breadcrumb bars (`Home › …` and `<Storage> › …`) with full-path tooltips.
  - Multi-selection row interactions (click, `⌘`-click, `⇧`-click, double-click folder open, context menu) and dual Send/Save header actions (`Send Files` / `Send N Items`, `Save to Mac` / `Save N Items`).
  - Internal bidirectional drag-and-drop (`.onDrag` + `DropDelegate` onto active pane or individual folder rows with `.copy` proposal, sage-green highlights, `.forbidden` rejection for invalid drops) plus **external Finder-to-Android** drops (`UTType.fileURL` local files & folders).
  - Keyboard shortcuts in `Navigate` menu (`⌘←` Back, `⌘→` Forward, `⌘↑` Parent Folder, `⌘R` Refresh Active Pane, `⌘A` Select All in Active Pane).

---

## 2. External Drag-and-Drop Status

| Flow | Mechanism | Status |
| --- | --- | --- |
| **Mac Pane → Android Pane** (single, multi, folders, pane or folder target) | `UTType.droidBridgeLocalBatch` + `DropDelegate` (`.copy`) | **IMPLEMENTED** (unit-tested via VM; interactive GUI drop pending user test) |
| **Android Pane → Mac Pane** (single, multi, folders, pane or folder target) | Session-bound `UTType.droidBridgeRemoteBatch` + `DropDelegate` (`.copy`) | **IMPLEMENTED** (unit-tested via VM; interactive GUI drop pending user test) |
| **External Finder → Android Pane / Folder** (files & folders) | `UTType.fileURL` extraction across multiple `NSItemProvider`s | **IMPLEMENTED** (drop handling & URL extraction built; live Finder drag pending user test) |
| **Android Pane → External Finder** | AppKit `NSDraggingSource` + `NSFilePromiseProvider` required (SwiftUI `.onDrag` alone cannot fulfill asynchronous Finder file promises without blocking or fabricating local URLs) | **PENDING** (accurately omitted rather than exposing fake/broken Finder drags; no fake local URLs created) |

---

## 3. Build, Unit Tests & Launch Evidence

Executed after final M2-A edits:

- **`./macOS/DroidBridgeCore/run_tests.sh`:** **PASS (`9/9` tests passed in `0.006 s`)**
- **`./macOS/DroidBridgeApp/run_tests.sh`:** **PASS (`11/11` tests passed in `0.248 s`)**, adding 5 M2-A tests:
  1. `Independent Mac & Android navigation histories track Back, Forward, Up, Home, Refresh and breadcrumbs`
  2. `Stale async remote directory responses do not overwrite newer navigation`
  3. `Multi-selection handles single, Command, Shift, Select All and focused pane shortcuts`
  4. `Mac quick locations enumerate favorites and mounted volumes safely without system pseudo-volumes`
  5. `Drag-and-drop validates payloads, rejects stale sessions, transfers batches/folders, prevents overwrites and preserves sources`
- **`./macOS/DroidBridgeApp/build_app.sh`:** **PASS** (`Mach-O 64-bit executable arm64`, `Identifier=com.droidbridge.macos`, `Signature=adhoc`)
- **Physical MTP pre-launch verification (`mtp-probe-cli probe`):** **PASS** (`Infinix X6871` / `Infinix GT 20 Pro`, `VID=0e8d PID=2008`, USB debugging OFF, `111.86 GiB` free of `224.78 GiB`, `19` root folders, `2` root files)
- **App Launch (`open -n ./macOS/DroidBridgeApp/build/DroidBridge.app`):** **PASS** (`Running instances: 1`, `Window: DroidBridge`, bounds `1172×831` at `(24, 69)`)

---

## 4. Isolated Interactive GUI Test Fixtures Prepared

Generated on Mac (under gitignored build folder) with SHA-256 checksums for user interactive verification (without altering personal files):

- Root folder: `macOS/DroidBridgeApp/build/m2a_gui_test/`
  - `drag_single.txt` — `SHA-256: 45e253dcde725d1b0dbfbd9f5b3b17dae985f9e8ac544883056e4ee2fce676be`
  - `SourceBundle/multi_alpha.txt` — `SHA-256: 441b4ececa548ac5a0bc3a3d5b96345f6cc540e3eb4161bd5bd11403fecae61d`
  - `SourceBundle/SubFolder/nested_bravo.txt` — `SHA-256: b5aa618a86c3fd96af3308614c7c985067a5a3e4bc99c6feab1a1bf76fcbc461`
  - `MacReceiveDrop/` — empty target directory for Android-to-Mac drop & overwrite collision testing

---

## 5. Known Limitations & Remaining Verification

1. **Interactive GUI Verification (`PENDING`):** Terminal environment lacks macOS Accessibility and Screen Recording TCC permissions (`screencapture` / UI scripting blocked), so physical clicking, dragging, keyboard shortcuts, and visual inspection of the live `DroidBridge.app` window require user verification.
2. **Android-to-External-Finder File Promises (`PENDING`):** Deferred intentionally per M2-A scope; requires AppKit `NSDraggingSource` + `NSFilePromiseProvider` wrapper rather than SwiftUI `.onDrag`.
3. **MediaTek USB Download Cancellation Delay (`~60 s`):** Inherited from `libmtp` `ptp_usb_control_cancel_request`; UI updates immediately and remains responsive.
