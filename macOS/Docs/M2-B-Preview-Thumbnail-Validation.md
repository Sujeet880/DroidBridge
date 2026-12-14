# DroidBridge macOS — M2-B: Native Quick Look, Thumbnail Grid, Search, Filter & Sorting

- **Milestone:** M2-B — Native Quick Look, Thumbnail Grid, Search, Filter & Sorting
- **Date:** 2026-12-14
- **Branch:** `dev/macos`
- **Bundle Identifier:** `com.droidbridge.macos` (`arm64`, ad-hoc signed)
- **Status:** **IMPLEMENTED & AUTOMATED/HARDWARE-BENCHMARK VERIFIED (PARTIAL — Interactive GUI Quick Look, Visual Grid Selection & User Screenshots PENDING User Execution)**

---

## 1. Native Preview & Thumbnail Architecture

### 1.1 Native macOS Preview APIs (`QuickLookUI`)
- **Implementation:** [PreviewService.swift](../DroidBridgeApp/Sources/DroidBridgeApp/PreviewService.swift)
- Uses `QLPreviewPanel.shared()` (`QLPreviewPanelDataSource`, `QLPreviewPanelDelegate`, and `QuickLookResponderAnchor` `NSViewRepresentable` responder control).
- **Primary Interactions:**
  - Press `Space` (or click the **Preview** eye toolbar button / row context menu **Quick Look**) on either Mac or Phone panes to open native Quick Look without stealing spaces inside active search fields (`NSApp?.keyWindow?.firstResponder is NSText`).
  - Press `Space` or `Escape` to close Quick Look and restore focus cleanly back to `DroidBridge`.
  - Left/Right arrow navigation steps through supported Mac files natively via `QLPreviewPanel` and cycles adjacent previewable Android items via `stepRemotePreview(delta:)` while keeping multi-selection state intact.
- **Supported Native Formats:** Checked via `PreviewSupportClassifier` (`UTType` + verified extensions): common images (`JPG`, `PNG`, `HEIC`, `GIF`, `WEBP`, `TIFF`, `BMP`, `SVG`), `PDF`, plain/rich text (`TXT`, `MD`, `RTF`, `CSV`, `JSON`, `XML`), supported videos/audio (`MP4`, `MOV`, `M4V`, `MP3`, `M4A`, `WAV`, `AAC`, `FLAC`), and Office documents (`DOC/DOCX`, `XLS/XLSX`, `PPT/PPTX`, `Pages`, `Numbers`, `Keynote`).
- **Unsupported Format Handling:** Files such as `.apk`, `.bin`, `.iso`, or folders route cleanly to `UnsupportedPreviewSheet` showing Name, Kind, Size, Modified Date (`Date unavailable` when missing), Source, and a friendly explanation instead of opening an empty preview or fabricating content.
- **Temporary Preview Cache & Cleanup (`TempPreviewStore`):**
  - App-managed staging under `FileManager.default.temporaryDirectory/DroidBridgePreviews/<session-token>/<sha256-prefix>/<filename>` preserving original extension and filename without exposing temporary hashes.
  - Bounded at `128 MiB` total and `30 min` max age; abandoned temp files are purged on init, session preview files are removed immediately on disconnect / `recoverSession()`, and cancelled/failed downloads delete partial staging files cleanly.
  - Files exceeding `25 MiB` (`26,214,400` bytes) require explicit user confirmation (`Download & Preview`) before transferring over USB MTP.

### 1.2 Mac & Android Thumbnail Generation & Caching
- **Implementation:** [ThumbnailCacheService.swift](../DroidBridgeApp/Sources/DroidBridgeApp/ThumbnailCacheService.swift), [CMTPBridge.c](../DroidBridgeCore/Sources/CMTPBridge/CMTPBridge.c), [USBMTPTransferEngine.swift](../DroidBridgeCore/Sources/DroidBridgeTransfer/USBMTPTransferEngine.swift)
- **Mac Thumbnails:** `QLThumbnailGenerator.shared` (`QuickLookThumbnailing`) as primary generator, with `ImageIO` `CGImageSourceCreateThumbnailAtIndex` downsampling (`kCGImageSourceThumbnailMaxPixelSize`, `kCGImageSourceShouldCache: false`, transform-aware) so full-resolution images are never unnecessarily decoded. Local concurrency bounded to `4` via `AsyncConcurrencyGate`.
- **Android Remote Thumbnails & Priority Queue:**
  - `USBMTPDeviceSession` maintains explicit `.high` vs `.low` priority queues serialized on its single owning `ioQueue`: transfers, folder navigation, metadata, and user-triggered Quick Look downloads execute ahead of background `.low` thumbnail requests, and remote thumbnails pause (`setRemotePausedForTransfer(true)`) during active transfers or recovery.
  - `CMTPBridge` queries `LIBMTP_Get_Thumbnail` first and falls back to `LIBMTP_Get_Representative_Sample` when unavailable (`db_mtp_get_thumbnail`).
  - **Infinix GT 20 Pro (`X6871`, `0e8d:2008`, USB debugging OFF) Capability:** Verified **`canFetchThumbnails = true`**, returning real thumbnails for **100/100** test images directly over MTP in `0.556 s`.
  - **Controlled Fallback:** When a device returns `nil` for a visual image (`mediaKind == .image`) and `size <= 4 MiB` (`4,194,304` bytes), `ThumbnailService` downloads to temporary staging, downsamples via `ImageIO`, stores the thumbnail, and deletes the temporary source immediately. Large files (`> 4 MiB`) and videos without MTP thumbnails show crisp SF Symbol icons rather than saturating USB.
- **Bounded Cache Policy (`BoundedThumbnailCache`):**
  - Memory: `NSCache` capped at `180` thumbnails / `48 MiB`.
  - Disk: App-managed `Library/Caches/DroidBridge/Thumbnails/` capped at `64 MiB` and `24 h` max age, using `SHA-256` digest filenames (`ThumbnailCacheKey` incorporating local path + `mtime` + size, or remote `deviceID` + `storageID` + `itemID` + `sessionToken` + `mtime` + size so stale MTP handles never collide across reconnects).
  - Lazy viewport loading (`onAppear`) with bounded prefetch window (`-2...+8` around visible index), request deduplication, and generation-counter cancellation upon folder navigation.

### 1.3 List / Grid Views, Search, File-Type Filters & Sorting
- **Implementation:** [BrowserViewModels.swift](../DroidBridgeApp/Sources/DroidBridgeApp/BrowserViewModels.swift), [ContentView.swift](../DroidBridgeApp/Sources/DroidBridgeApp/ContentView.swift)
- **Independent List & Grid Views:** Independent persisted `PaneViewMode` per pane (`droidbridge.viewMode.mac`, `droidbridge.viewMode.android`) plus persisted grid size (`96...160 pt`, default `118 pt`, presets Small `100 pt`, Medium `118 pt`, Large `144 pt`). Grid uses lazy adaptive columns (`GridItem(.adaptive(minimum:maximum:))`) and aspect-fit thumbnails (`aspectRatio(contentMode: .fit)`) preserving visual framing and full multi-selection (`click`, `⌘`-click, `⇧`-click, `⌘A`) without per-row checkbox clutter.
- **In-Folder Search:** Case-insensitive filtering over already enumerated items (no recursive full-device MTP scans on keystrokes), clear button, and visible match counts (`displayed/total`).
- **File-Type Filters:** `All Items`, `Photos`, `Videos`, `Audio`, `Documents`, and `Folders` combining `UTType` (`URLResourceKey.contentTypeKey` locally) and `RemoteItem.mediaKind` mapped from `LIBMTP_filetype_t` (resolving container overlap such as `.m4a`).
- **Sorting:** `Name` (`localizedStandardCompare` natural ordering), `Size`, `Date Modified` (deterministic placement without fabricating missing Android dates), and `Kind`, in ascending/descending order with folders grouped cleanly and stable tie ordering.

---

## 2. Verification & Hardware Benchmark Evidence

| Check | Result | Measured Evidence |
| --- | --- | --- |
| **`DroidBridgeCore` Unit Suite** (`./macOS/DroidBridgeCore/run_tests.sh`) | **PASS** | `10/10` passed in `0.006 s` (includes `RemoteMediaKind` & thumbnail capability test) |
| **`DroidBridgeApp` Unit Suite** (`./macOS/DroidBridgeApp/run_tests.sh`) | **PASS** | `16/16` passed in `0.875 s` (includes 5 M2-B tests: view persistence, cache keys & bounded eviction, remote MTP/fallback & cancellation/transfer pause, search/filter/natural sort without fake dates, temp preview cleanup & unsupported/large preview policy) |
| **Native `arm64` `.app` Build & Sign** (`./macOS/DroidBridgeApp/build_app.sh`) | **PASS** | `Mach-O 64-bit executable arm64`, `Identifier=com.droidbridge.macos`, `Signature=adhoc` |
| **Physical 100-Image MTP Benchmark** (`mtp-probe-cli test-thumbnails` on Infinix GT 20 Pro, USB debugging OFF) | **PASS** | Uploaded `100` test `.bmp` images (`9.87 s`), listed `100` items (`0.128 s`, `mediaKinds=100`), queried `100` MTP thumbnails via `fetchThumbnailData` in **`0.556 s` (`hits=100`, `unavailable/fallback_needed=0`)**, verified SHA-256 on 5 round-trip files (`0.089 s`), cleaned up all `100` objects + test folder (`4.73 s`), closed session cleanly (`state=closed`) |
| **App Launch** (`open -n ./macOS/DroidBridgeApp/build/DroidBridge.app`) | **PASS** | `Running instances: 1` |
| **Live Interactive GUI Quick Look / Grid / Filter / Screenshots** | **PENDING** | Blocked in automated terminal by macOS Accessibility / Screen Recording TCC; staged `macOS/DroidBridgeApp/build/m2b_gui_test/` fixtures with recorded SHA-256 for user verification |

---

## 3. Known Limitations & Pending Checks
1. **Interactive GUI Verification & User Screenshots (`PENDING`):** Terminal environment lacks macOS Screen Recording and Accessibility TCC permissions; manual user verification requested for Spacebar Quick Look, List/Grid view switching, 100-image grid scroll responsiveness, multi-selection in Grid view, search/filter/sort controls, and Dark/Light screenshots.
2. **Android → External Finder Promised Files (`PENDING`):** Deferred intentionally from M2-A (`NSFilePromiseProvider` requires AppKit drag-source wrapper).
3. **MediaTek Download Cancellation Timeout (`~60 s`):** Inherited `libmtp` `ptp_usb_control_cancel_request` behavior already handled by async UI states + `recoverSession`.
