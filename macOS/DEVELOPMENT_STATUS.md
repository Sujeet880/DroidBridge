# DroidBridge — macOS Development Status

- **Current Phase & Milestone:** **M3-A + Prompt 12A Drag-and-Drop Fixes Complete (automated/probe/packaging scope) — USB Release Readiness: NOT READY** (`M1-B COMPLETE`; core navigation, Grid thumbnails, Quick Look, multi-selection, Mac→Android drag, Copy/Paste, file management, USB reconnect, and Dark/Light themes **PASSED** user GUI acceptance; Prompt 12A fixed Android→Mac & Android→Finder drag-and-drop with `10/10` Core + `24/24` App tests passing and rebuilt `DroidBridge.app` launched; user retest of Android→Mac, Android→Finder, and Transfer Queue/History remains **NOT TESTED**). Phase 2 Wi-Fi W1 **Not Started**.
- **Active Branch:** `dev/macos`
- **Last Synchronized Protocol Baseline:** `9a1a93d51e200339f1c5929f5fe6badea790cf06` (`Docs/PROTOCOL.md` v1.0 — `APPROVED FOR IMPLEMENTATION`)
- **Cross-Platform Context:** Reviewed `origin/dev/android:Android/DEVELOPMENT_STATUS.md`.

---

## Completed Capabilities (`macOS/`)

- **M1-A (`90c21e8`):** macOS ARM64 environment audit, `libmtp 1.1.23` / `libusb 1.0.30` / `pkgconf 3.0.11`, native C probe, physical MTP connectivity.
- **M1-B (COMPLETE):**
  - Transport-neutral Swift/C engine (`macOS/DroidBridgeCore/`) with opaque IDs, single-owner serial `DispatchQueue` with priority scheduling (`.high` transfers/navigation ahead of `.low` thumbnails), C11 atomic cancellation, `RetryPolicy`, `recoverSession(closing:)`, `LIBMTP_Get_Thumbnail` / `LIBMTP_Get_Representative_Sample`, `LIBMTP_filetype_t` media kind mapping (`RemoteMediaKind`), and `LIBMTP_Check_Specific_Device` disconnect detection.
  - CLI validation harness (`mtp-probe-cli`) verifying `probe`, `validate-all`, `watch-disconnect-reconnect`, `watch-mid-upload-disconnect`, `watch-mid-download-disconnect`, and `test-thumbnails`.
- **M1-C & M2-A (`macOS/DroidBridgeApp/`):**
  - Native SwiftUI/AppKit macOS application bundle (`com.droidbridge.macos`, `arm64`, ad-hoc signed, built with Command Line Tools without requiring full Xcode).
  - Centralized Production UI/UX v1.0 design system (`DroidBridgeTheme.swift`) preserving exact dark tokens (`#191B18` background, `#282B24` surface, `#131512` navigation surface, `#C2CB9C` sage-green accent, `#EEEBDD` ivory text) and light palette (`#F4F3EB`, `#505E38`, etc.) with live Dark (default) / System / Light switching in `SettingsView`.
  - Finder-like independent Mac & Phone Back/Forward/Up/Home/Refresh navigation, clickable breadcrumbs, collapsible Mac Favorites & dynamic mounted volumes sidebar, desktop multi-selection, keyboard shortcuts, internal bidirectional Copy drag-and-drop, and Finder → Android `.fileURL` drop.
- **M2-B (`macOS/DroidBridgeApp/`):**
  - **Native Quick Look (`QuickLookUI` / `QLPreviewPanel`):** Space/Escape toggle, preview button & context menu, arrow navigation across Mac & Phone items, loading & cancellation bar for Android downloads, explicit user confirmation above `25 MiB`, `UnsupportedPreviewSheet` metadata card for unsupported formats, and bounded `TempPreviewStore` (`128 MiB` / `30 min` + immediate disconnect/recovery session cleanup).
  - **Thumbnails & Bounded Caching:** Mac `QLThumbnailGenerator` + `ImageIO` downsampling; Android `LIBMTP_Get_Thumbnail` / `LIBMTP_Get_Representative_Sample` with bounded `<= 4 MiB` image fallback; `BoundedThumbnailCache` (`180` / `48 MiB` RAM, `64 MiB` / `24 h` SHA-256 disk cache), session-token cache keys, lazy prefetch window, generation-guarded cancellation, and automatic pause during explicit file transfers.
  - **List / Grid Views, Search, File-Type Filter & Sorting:** Independent persisted List/Grid toggles and adjustable grid sizing (`96...160 pt`), aspect-fit grid tiles preserving multi-selection, case-insensitive in-folder search, `All / Photos / Videos / Audio / Documents / Folders` filters using `UTType` + `RemoteMediaKind`, and natural sorting by Name / Size / Date Modified / Kind without fabricating missing Android dates.

- **M2-C & M2-D (`macOS/DroidBridgeApp/`):**
  - **Complete File Management & Clipboard:** Toolbar/shortcut/context-menu New Folder (`⌘⇧N`), Rename (`Return`), Get Info (`⌘I`), and Delete (`⌘⌫`) with explicit confirmation distinguishing Mac Trash (`trashItem`) vs permanent Android deletion (`deleteRecursively`); multi-item Mac↔Mac, Mac/Finder→Android, and session-validated Android→Mac Copy/Paste (`⌘C`/`⌘V` via `AppClipboardManager`).
  - **Centralized Transfer Queue & History:** Sequential multi-batch queue (`TransferQueueCoordinator`) with individual queued-item cancellation, `Cancel All`, real speed/ETA, safe collision-only retry (partial uploads forbidden), persistent bounded `100`-entry `TransferHistoryStore`, `TransfersPanelSheet`, and `Show in Finder`.
  - **Android → External Finder Integration:** AppKit `NSFilePromiseProvider` + `NSDraggingSource` (`FinderPromiseDragSupport.swift`) supporting single and multi-file drops dragged from DroidBridge directly to Finder/Desktop with copy-only semantics, `.fail` collision protection, and partial cleanup; external Finder folder promises are treated as unsupported until GUI-verified (folders continue supporting internal Mac-pane drag-and-drop and `Save to Mac`).
- **M2-E (`macOS/DroidBridgeApp/`):**
  - **Custom Native App Icon (`Resources/AppIcon.icns`):** Reproducible CoreGraphics generator (`Resources/generate_app_icon.swift`) rendering warm charcoal (`#191B18`) squircle, `#393D34` hairline border, `#282B24`/`#C2CB9C` device pillars, and bidirectional `#C2CB9C`/`#EEEBDD` bridge spans across `10` sizes (`16x16`..`512x512@2x`), bundled via `build_app.sh` (`CFBundleIconFile=AppIcon`) and loaded in `DroidBridgeApp.init()`.
  - **Functional Settings Window (`SettingsView.swift`):** Compact `470 pt` settings covering Appearance (`Dark`/`Light`/`System`), Default Mac startup folder picker/reset (`BrowserPreferencesKeys.defaultLocalDirectoryPath`), Mac/Phone List/Grid defaults & thumbnail size, real-time thumbnail/preview cache disk usage + `Clear Caches`, `Clear History`, and `About DroidBridge` (`AppIcon` + app version).
  - **Production UI Polish & Race Fix:** Removed redundant toolbar `Choose…` button and duplicate `Transfers` footer link, prevented action-button wrapping at minimum width, added search field accessibility label, refined `LocalMacPane` `minWidth`, and hardened queued-to-active `TransferCancellationToken` cancellation handoff in `TransferQueueService.swift`. See [M2-E Validation Report](Docs/M2-E-UI-Settings-Icon-Validation.md).
- **M3-A (`macOS/DroidBridgeApp/`):**
  - **External Finder Folder-Promise Guard:** Added `RemoteInternalBatchPasteboardItem` in `FinderPromiseDragSupport.swift` and `TransferError.unsupportedOperation` guard in `AppViewModel.performFinderPromiseDownload` so directory/mixed drags preserve internal Mac-pane drag-and-drop while never exposing unverified folder promises to Finder.
  - **Queue Failure / Cancellation Ordering & Pre-Start Cancel Fix:** Fixed `TransferQueueService.drainQueue()` so `onTransferFailure` and `onQueueIdle` complete before `markBatchItemFinished`, and ensured pre-start cancelled items transition cleanly out of `.cancelling`.
  - **Prompt 12A Android-to-Mac & Android-to-Finder Drag-and-Drop Fixes:** Replaced passive `mouseDragged` in `OverlayNSView` with synchronous `window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], ...)`, added `override init()` + `convenience init(remoteItem:batchPayloadData:delegate:)` on `RemoteFilePromiseProvider` (fixing Objective-C runtime fatal `init()` error) with `DispatchSemaphore`-serialized multi-file `workQueue` execution, declared `UTExportedTypeDeclarations` in `Info.plist`, and replaced `LocalPaneDropDelegate` with AppKit `LocalRemoteDropOverlay` (`NSDraggingDestination` gated by `isDraggingRemoteItems`) + `LocalFolderDropMarkerOverlay` (`bounds` + `visibleRect` check).
  - **Packaging Dependency & License Audit:** Inspected `otool -L`, `codesign -dvvv`, Homebrew prefixes, and `LGPL-2.1-or-later` `COPYING` files (`libmtp 1.1.23`, `libusb 1.0.30`). See [M3-A Validation Report](Docs/M3-A-USB-Acceptance-Validation.md).

---

## Physical Hardware Test Results (`Infinix GT 20 Pro` / `X6871`)

- **USB Debugging OFF:** **PASS** (`0e8d:2008`, `MTP@0` `6/1/1`, `ADB Interface` absent).
- **Storage, Browsing & File Transfers (`100 MiB`, `0 B`, Binary, Spaces, Unicode, Recursive Folders):** **PASS** (SHA-256 verified; Upload `29.05 MiB/s`, Download `28.53 MiB/s`).
- **Upload & Download Cancellation Lifecycle & Idle / Mid-Transfer Disconnect Recovery:** **PASS**.
- **M2-B Physical 100-Image MTP Thumbnail Benchmark (`mtp-probe-cli test-thumbnails`):** **PASS** — `canFetchThumbnails=true`, uploaded `100` `.bmp` images (`9.87 s`), listed `100` items with `mediaKinds=100` (`0.128 s`), retrieved **`100/100` real MTP thumbnails in `0.556 s`** (`unavailable/fallback_needed=0`), verified SHA-256 round-trip on 5 selected images (`0.089 s`), cleaned up all `100` objects (`4.73 s`), closed cleanly.
- **Native GUI Application (`DroidBridge.app`):** Core navigation, Grid thumbnails, Spacebar Quick Look, multi-selection, Mac→Android drag, Copy/Paste, file management, USB disconnect/reconnect, and Dark/Light themes **PASSED** user testing on `eb0ab13`; rebuilt & launched Prompt 12A candidate (`com.droidbridge.macos`, `arm64`, `CFBundleIconFile=AppIcon`, `Signature=adhoc`, single running instance `PID 23625`); post-edit `mtp-probe-cli probe` verified `Infinix GT 20 Pro` (`usb:0e8d:2008:1:2`, `total=224.78 GiB free=111.46 GiB`, `19` folders + `3` files, `closed`). Retest of Android→Mac drag, Android→Finder file promises, and Transfer Queue/History (`macOS/Docs/M3-A-USB-Acceptance-Validation.md`) remain **NOT TESTED** pending user confirmation.

---

## Automated Test Results (Isolated from Hardware)

- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** (`10/10` tests in `1` suite in `0.007 s`).
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** (`24/24` tests in `2` suites in `0.955 s`).

---

## Known Limitations & Pending Tests

1. **Interactive GUI verification & screenshots:** Blocked in automated terminal by macOS TCC (Screen Recording & Accessibility permissions); pending user interactive testing & screenshots.
2. **Pause/Resume:** Intentionally omitted as `libmtp` USB MTP backend does not support mid-file pause/resume checkpoints.
3. **Download cancellation native timeout (`~60 s`):** Inherited from `libmtp` `ptp_usb_control_cancel_request` on MediaTek Android and requires `recoverSession`; UI updates immediately and stays responsive.
4. **Full `Xcode.app` & signing identity:** Not required for current SwiftPM `.app` builds; needed later for `.xcodeproj`/DMG distribution.

## Current Blockers

- **NONE** for USB core, M2-A/M2-B code completion, or W1 preparation.

---

## Dependency & Licensing Considerations

- Development dependencies (`libmtp 1.1.23`, `libusb 1.0.30` `LGPL-2.1-or-later`; `pkgconf 3.0.11` `ISC`) remain Homebrew dev-only.
- Future standalone DMG packaging must bundle `libmtp.9.dylib` and `libusb-1.0.0.dylib` in `Contents/Frameworks/`, rewrite `/opt/homebrew/opt/...` paths via `install_name_tool` to `@rpath`, code-sign, and include LGPL-2.1 notices.

---

## Wi-Fi W1 Readiness & Next Authorized Tasks

- **W1 Implementation Status:** **NOT STARTED** (`PROTOCOL.md` v1.0 and `Shared/WIFI_V1_FIXTURES.json` synchronized and reviewed; USB remains independent of Wi-Fi).
- **Immediate Next Step:** Execute the interactive GUI acceptance checklist & baseline SHA-256 verification in `macOS/Docs/M3-A-USB-Acceptance-Validation.md` to unblock standalone DMG packaging (Prompt 13), or proceed to isolated **Wi-Fi W1** (`_droidbridge._tcp.local.` DNS-SD, Keychain ECDSA P-256 + `spki` pin, TLS 1.3/1.2 HTTP/1.1 server, QR invite & `POST /v1/pair`) when authorized by Master Control.
