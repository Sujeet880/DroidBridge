# DroidBridge — macOS Development Status

- **Current Phase & Milestone:** **Wi-Fi W1 Local Hardening & Live Pairing COMPLETE — Reconnect Verification Pending (PARTIAL)**; **M3-B / USB `1.0.2` Release Packaged & Installed**. (`18/18` Core [`11` USB + `7` Wi-Fi W1] + `28/28` App tests **PASS**; initial live Android–macOS QR pairing, Mac approval, connected status, revocation, `Pairing Required`, and re-pairing **PASS**; automated restart + changed ephemeral port reconnect & zero-write auth tests **PASS**; live updated dev-app + physical phone restart / network-drop reconnect check and `1.0.2` interactive USB spot-check remain **NOT TESTED**).
- **Active Branch:** `dev/macos`
- **Last Synchronized Protocol Baseline:** `9a1a93d51e200339f1c5929f5fe6badea790cf06` (`Docs/PROTOCOL.md` v1.0 — `APPROVED FOR IMPLEMENTATION`)
- **Cross-Platform Context:** Reviewed `origin/dev/android:Android/DEVELOPMENT_STATUS.md` (`acc41a018eadf4a2e0375204874a1129bb585de0` — Android `0.1.5` IPv6 scope fix + `NsdDiscoveryManager.onAvailable` reconnect recovery). Note for Android coordination: when `WifiDeviceRepository` stops NSD discovery (`stopDiscovery()`) while backgrounded, re-entering Android's Mac list must re-invoke `startDiscovery()` (rather than relying only on cached `lastKnownPort`) so changed macOS ephemeral ports are rediscovered immediately without manual IP/port entry.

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
- **M3-B, Patch `1.0.1` & Prompt 13B `1.0.2` (`macOS/DroidBridgeApp/`):**
  - **Standalone ARM64 Release App & DMG (`build_app.sh --release`, `package_dmg.sh`):** Builds `-c release` (`1.0.2`, build `3`, `com.droidbridge.macos`), bundles `libmtp 1.1.23` (`@rpath/libmtp.9.dylib`) and `libusb 1.0.30` (`@loader_path/libusb-1.0.0.dylib`) in `Contents/Frameworks/`, strips `/opt/homebrew` & `/Library/Developer` references, sets `LSMinimumSystemVersion=26.0` (matching actual `minos 26.0` of bundled libraries), bundles LGPL-2.1 notices (`Contents/Resources/Licenses/` + DMG `Licenses/`), signs bottom-up (ad-hoc), and creates verified `build/DroidBridge-1.0.2-arm64-USB.dmg` (`2,258,070` bytes, SHA-256 `1117b9610a1f0f3aa7595f26b54c1e93ba5c5c2d2411106b4ea10dfd5310d0d1`) while preserving `build/DroidBridge-1.0.0-arm64-USB.dmg` and `build/DroidBridge-1.0.1-arm64-USB.dmg` as fallback installers.
  - **Prompt 13A Installed Thumbnail & Quick Look Fixes (Preserved):** `pixelDimension` cache-key alignment across `prefetchWindowRemote(...)` and `remoteThumbnailImage(...)`, visible remote thumbnail refresh on `gridTileSize` change, `NSImage(data:)` fallback, and `NSText` search focus resignation + `QLPreviewPanel` lifecycle tracking.
  - **Prompt 13B Refined File Conflict Dialog & Waiting Transfer State:**
    - Updated `TransferConflictDialog` title to `"File already exists"` (or `"Folder already exists"`), replaced direction/technical copy with one concise destination sentence, displayed the colliding filename once, compacted Existing/Incoming size & friendly relative date (`Today`/`Yesterday`) comparison rows, added `Save new copy as` (`proposedKeepBothName`) preview before confirming `Keep Both`, and hid `"Apply to all conflicts in this transfer"` when no additional batch items remain (`showsApplyToAllOption`).
    - Updated `.awaitingConflictResolution` / `.waitingForConflictResolution` banners across the footer bar (`TransferFooterBar`) and `TransfersPanelSheet` (`TransfersView`) to display `"Waiting for your choice"` without misleading `"Zero KB"` byte metrics until transfer execution resumes.
- **Wi-Fi W1 (`macOS/DroidBridgeCore/Sources/DroidBridgeWiFi/`, `macOS/DroidBridgeApp/`):**
  - **Protocol & Crypto Identity:** Independent `DroidBridgeWiFi` module built with `apple/swift-nio` (`2.106.0`, `NIOHTTP1`) and `apple/swift-certificates` (`1.22.0`). Keychain-protected ECDSA P-256 permanent private key + self-signed X.509 v3 leaf cert (`serverAuth`), persistent `macId` UUIDv4, canonical full-DER `SubjectPublicKeyInfo` SHA-256 pin preserved across certificate renewal (`8574f58`), explicit `SecIdentityCopyCertificate` revalidation, and `Shared/WIFI_V1_FIXTURES.json` strict JSON / duplicate-key / traversal validation.
  - **DNS-SD & TLS 1.2/1.3 Server:** `NWListener` + `NWProtocolTLS` supporting TLS 1.3 (`0x1301`–`0x1303`) and TLS 1.2 (`ECDHE_ECDSA_WITH_AES_128/256_GCM`), rejecting TLS 1.1 and non-local network peers, advertising `_droidbridge._tcp.local.` (`v=1`, `id`, `name`) on an ephemeral port, `NWPathMonitor` IP-change Bonjour refresh, clean `NSApplication.willTerminateNotification` teardown, and `NWBrowser` peer discovery.
  - **Secure Pairing, Keychain Reduction & Trust Store:** Memory-only 32-byte single-use invitations (`120 s` TTL, cleared when pairing UI closes), bounded confirmation (`<= 60 s`), per-peer sliding-window rate limiter (`429 RATE_LIMITED`), Keychain `TrustedDeviceStore` (`POST /v1/pair`, `GET /v1/info`, `DELETE /v1/pairing`) avoiding `SecItemUpdate` writes on reconnect authentication, non-secret `wifi_public_identity.json` (`0600`) migration preserving existing `macId`/SPKI without key rotation, and process-wide `keychainLock`. Remaining rebuild Keychain prompts on dev builds are caused by ad-hoc `cdhash` changes (`TeamIdentifier=not set`), whereas same-binary restarts and reconnects need zero extra prompts once authorized.
  - **Native Pairing UI (`WiFiPairingSheet`):** Toolbar `Wi-Fi Pair` button, crisp `320×320 pt` QR display (`520 px`, quiet zone, `.interpolation(.none)`) with **Expand QR** (`480×480 pt`), live countdown + **Generate New Code**, collapsed **Manual Connection Details** (`host:port` + **Copy Pairing Code**), explicit approval card, Trusted Phones revocation, `SettingsView` toggle, and removal of `_droidbridge._tcp` debug lists (`Info.plist` `NSBonjourServices` + `NSLocalNetworkUsageDescription`). See [W1 Validation Report](Docs/W1-Discovery-Pairing-Validation.md).
  - **Centralized Duplicate Filename Conflict Resolution & Primary Action Consistency:**
    - Added themed `TransferConflictDialog` (`Keep Both` recommended primary action, `Skip`, `Cancel`, and `Apply to all remaining conflicts in this batch`, showing existing & incoming filenames, sizes, and modification dates when available) while keeping `.fail` overwrite guards in `USBMTPTransferEngine` / `LocalBrowserService` / Finder file promises.
    - Enhanced `CollisionResolver.uniqueName(...)` (case-insensitive matching, preserved extensions, Unicode, hidden dotfiles, dotted directories, and incrementing `Photo (1).jpg` → `Photo (2).jpg`) and wired `.waitingForConflictResolution`, live destination checking before writes, `TransferHistoryOutcome.skipped`, and Mac→Mac paste conflict resolution.
    - Aligned `Send Files` and `Save to Mac` button emphasis with focused pane & selection state while guarding Space/Return shortcuts during conflict sheets.
  - See [M3-B Validation Report](Docs/M3-B-DMG-Release-Validation.md).

---

## Physical Hardware Test Results (`Infinix GT 20 Pro` / `X6871`)

- **USB Debugging OFF:** **PASS** (`0e8d:2008`, `MTP@0` `6/1/1`, `ADB Interface` absent).
- **Storage, Browsing & File Transfers (`100 MiB`, `0 B`, Binary, Spaces, Unicode, Recursive Folders):** **PASS** (SHA-256 verified; Upload `29.05 MiB/s`, Download `28.53 MiB/s`).
- **Upload & Download Cancellation Lifecycle & Idle / Mid-Transfer Disconnect Recovery:** **PASS**.
- **M2-B Physical 100-Image MTP Thumbnail Benchmark (`mtp-probe-cli test-thumbnails`):** **PASS** — `canFetchThumbnails=true`, uploaded `100` `.bmp` images (`9.87 s`), listed `100` items with `mediaKinds=100` (`0.128 s`), retrieved **`100/100` real MTP thumbnails in `0.556 s`** (`unavailable/fallback_needed=0`), verified SHA-256 round-trip on 5 selected images (`0.089 s`), cleaned up all `100` objects (`4.73 s`), closed cleanly.
- **Native GUI Application & Installed Release (`DroidBridge.app` `1.0.2` Build `3`):** All **12/12** user GUI acceptance checks passed on `430bae5`; physical `mtp-probe-cli validate-all` passed (`27.92` / `28.26 MiB/s` on `100 MiB`); `mtp-probe-cli test-thumbnails` confirmed `100/100` physical MTP thumbnail hits in `0.672 s`; isolated physical duplicate `Keep Both` tests against `Infinix GT 20 Pro` matched byte-for-byte SHA-256 in both directions. `DroidBridge-1.0.2-arm64-USB.dmg` installed with user authorization into `/Applications/DroidBridge.app` and launched (`PID 32239`), verified via `lsof -p 32239` loading strictly `/Applications/DroidBridge.app/Contents/Frameworks/libusb-1.0.0.dylib`, `libmtp.9.dylib`, and `Resources/AppIcon.icns`. Interactive GUI verification of `1.0.2` thumbnails, Spacebar Quick Look, and the refined `"File already exists"` dialog inside `/Applications/DroidBridge.app` plus clean-Mac testing remain **NOT TESTED**.

- **Live Wi-Fi W1 User Acceptance (`Infinix GT 20 Pro` on `8574f58`):** **PASS (6/6)** — QR pairing, explicit Mac approval, secure connected status, trusted-device revocation, `Pairing Required` after revocation, and re-pairing passed interactively. Physical-phone restart / network-drop trusted reconnect & `320/480 pt` QR UI check on Prompt 14C dev build (`PID 60151`) remain **NOT TESTED** pending user's one-time SecurityAgent **Always Allow**.

---

## Automated Test Results (Isolated from Hardware)

- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** (`18/18` tests in `2` suites in `1.059 s` — `11/11` USB Transfer + `7/7` Wi-Fi W1).
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** (`28/28` tests in `2` suites in `45.646 s`).

---

## Known Limitations & Pending Tests

1. **Pending Live Physical Trusted Reconnect & `1.0.2` USB Spot-Check:** Live physical phone ↔ updated macOS dev app restart / network-drop / changed-port reconnect (`PID 60151`, awaiting SecurityAgent **Always Allow**), interactive GUI spot-check inside `/Applications/DroidBridge.app` `1.0.2`, and clean-Mac testing remain **NOT TESTED**.
2. **Ad-Hoc Signing vs Keychain Prompts:** Development builds use ad-hoc signing (`cdhash` designated requirement), so rebuilding the binary invalidates macOS Keychain ACLs once per build; same-binary restarts and trusted reconnects require 0 extra prompts after approval, and Apple Developer / Developer ID signing resolves per-build prompts in production.
3. **Pause/Resume & External Finder folder promises:** Intentionally omitted (`libmtp` lacks pause/resume checkpoints; external Finder recursive-folder promises remain unsupported while internal folder drag & `Save to Mac` are supported).
4. **Download cancellation native timeout (`~60 s`):** Inherited from `libmtp` `ptp_usb_control_cancel_request` on MediaTek Android and requires `recoverSession`; UI updates immediately and stays responsive.
5. **Ad-hoc signing & macOS `26.0+` target:** Personal-use ad-hoc signed build (`spctl`: rejected; requires right-click Open / Privacy & Security approval) targeting `macOS 26.0+` (`arm64`) due to bundled Homebrew `libmtp 1.1.23` / `libusb 1.0.30` build targets. Full `Xcode.app` + Developer ID / notarization needed before public release.

## Current Blockers

- **NONE** for USB core, M2-A/M2-B code completion, or W1 preparation.

---

## Dependency & Licensing Considerations

- Development dependencies (`libmtp 1.1.23`, `libusb 1.0.30` `LGPL-2.1-or-later`; `pkgconf 3.0.11` `ISC`) are bundled in `DroidBridge.app/Contents/Frameworks/` via `build_app.sh --release`; Wi-Fi W1 statically compiles official Apache-2.0 Swift packages (`apple/swift-nio`, `apple/swift-certificates`, `apple/swift-crypto`, `apple/swift-asn1`, `apple/swift-collections`, `apple/swift-atomics`, `apple/swift-system`).
- Public redistribution additionally requires fulfilling `LGPL-2.1-or-later` source-availability / written-offer and library-replacement documentation alongside Apple Developer ID signing / notarization.

---

## Wi-Fi W1 Status & Next Authorized Tasks

- **W1 Implementation Status:** **PARTIAL** (Local server, Keychain ECDSA P-256 + `wifi_public_identity.json` cache, TLS 1.2/1.3, SPKI pin, DNS-SD `_droidbridge._tcp`, `320/480 pt` QR pairing UI, Keychain write reduction, `NWPathMonitor` Bonjour refresh, `18/18` Core + `28/28` App automated tests, and initial 6/6 live Android–macOS pairing/revocation/re-pairing **PASS**; live physical-phone trusted reconnect across dev-app restart & network drop remains **NOT TESTED** interactively).
- **Immediate Next Step:** Authorize SecurityAgent Login Keychain access (**Always Allow**) for the rebuilt dev app (`PID 60151`), verify physical-phone trusted reconnect across Mac app restart + Wi-Fi interruption + expanded `320/480 pt` QR UI, then await Master Control sign-off before W2.
