# DroidBridge — macOS Development Status

- **Current Phase & Milestone:** Phase 1 / Phase 2 Desktop Polish — **M1-B COMPLETE**; **M1-C PARTIAL** (live GUI upload/download & user screenshots pending); **M2-A IMPLEMENTED & AUTOMATED-VERIFIED (PARTIAL)** (Finder-like Back/Forward/Up/Home/Refresh navigation, clickable breadcrumbs, Mac Favorites & mounted volumes sidebar, multi-selection, keyboard shortcuts, internal bidirectional + Finder-to-Android drag-and-drop built, signed, launched onscreen; interactive GUI verification & Android-to-Finder file promises pending). Phase 2 Wi-Fi W1 **Not Started**.
- **Active Branch:** `dev/macos`
- **Last Synchronized Protocol Baseline:** `9a1a93d51e200339f1c5929f5fe6badea790cf06` (`Docs/PROTOCOL.md` v1.0 — `APPROVED FOR IMPLEMENTATION`)
- **Cross-Platform Context:** Reviewed `origin/dev/android:Android/DEVELOPMENT_STATUS.md`.

---

## Completed Capabilities (`macOS/`)

- **M1-A (`90c21e8`):** macOS ARM64 environment audit, `libmtp 1.1.23` / `libusb 1.0.30` / `pkgconf 3.0.11`, native C probe, physical MTP connectivity.
- **M1-B (COMPLETE):**
  - Transport-neutral Swift/C engine (`macOS/DroidBridgeCore/`) with opaque IDs, single-owner serial `DispatchQueue`, C11 atomic cancellation, `RetryPolicy`, `recoverSession(closing:)`, and `LIBMTP_Check_Specific_Device` disconnect detection.
  - CLI validation harness (`mtp-probe-cli`) verifying `probe`, `validate-all`, `watch-disconnect-reconnect`, `watch-mid-upload-disconnect`, and `watch-mid-download-disconnect`.
- **M1-C & M2-A (`macOS/DroidBridgeApp/`):**
  - Native SwiftUI/AppKit macOS application bundle (`com.droidbridge.macos`, `arm64`, ad-hoc signed, built with Command Line Tools without requiring full Xcode).
  - Centralized Production UI/UX v1.0 design system (`DroidBridgeTheme.swift`) preserving exact dark tokens (`#191B18` background, `#282B24` surface, `#131512` navigation surface, `#C2CB9C` sage-green accent, `#EEEBDD` ivory text) and light palette (`#F4F3EB`, `#505E38`, etc.) with live Dark (default) / System / Light switching in `SettingsView`.
  - **Finder-Like Navigation & Mac Access:** Launch directly into Mac Home folder, collapsible Mac Favorites & dynamic mounted volumes sidebar, independent Mac & Phone navigation histories (`Back`, `Forward`, `Up`, `Home`, `Refresh`) with stale-async generation guards, clickable breadcrumb bars (`Home › …`, `<Storage> › …`), optional `Choose Folder…` / permission notice fallback, and keyboard shortcuts (`⌘←`, `⌘→`, `⌘↑`, `⌘R`, `⌘A`).
  - **Multi-Selection & Bidirectional Drag-and-Drop:** Desktop click, `⌘`-click, `⇧`-click, `⌘A` selection per pane; sequential multi-file & recursive folder Send/Save; internal bidirectional drag-and-drop (Mac ↔ Phone, onto pane or subfolder rows, sage-green drop feedback, session-token validation, drop deduplication, `.fail` collision protection, copy-never-move); and external **Finder → Android** `.fileURL` drag-and-drop.
  - **Android → External Finder:** Explicitly **PENDING** (requires AppKit `NSFilePromiseProvider`; not faked with invalid local URLs).

---

## Physical Hardware Test Results (`Infinix GT 20 Pro` / `X6871`)

- **USB Debugging OFF:** **PASS** (`0e8d:2008`, `MTP@0` `6/1/1`, `ADB Interface` absent; re-verified prior to M2-A app launch via `mtp-probe-cli probe`: `111.86 GiB` free / `224.78 GiB` total, `19` root folders, `2` files).
- **Storage, Browsing & File Transfers (`100 MiB`, `0 B`, Binary, Spaces, Unicode, Recursive Folders):** **PASS** (SHA-256 verified).
- **Measured Performance (`100 MiB`):** Upload `3.44 s` (`29.05 MiB/s`, `6405` callbacks); Download `3.50 s` (`28.53 MiB/s`, `6404` callbacks).
- **Upload & Download Cancellation Lifecycle:** **PASS** (`cancellationRequested` -> `cancelling` -> `recoveryRequired` -> `cancelled`, `recoverSession` recovery verified).
- **Physical Idle Disconnect / Reconnect / Recovery:** **PASS**.
- **Physical Mid-Upload Disconnect (`48.0%` of `2000 MiB`):** **PASS**.
- **Physical Mid-Download Disconnect (`12.8%` of `2500 MiB`):** **PASS**.
- **Native GUI Application (`DroidBridge.app`):** Rebuilt & launched onscreen (`1172×831` window active); interactive GUI upload/download (`macOS/DroidBridgeApp/build/gui_test/downloaded/` empty), M2-A interactive navigation/drag-and-drop (`m2a_gui_test/` fixtures staged), and user Dark/Light screenshots **PENDING** user verification.

---

## Automated Test Results (Isolated from Hardware)

- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** (`9/9` tests in `0.006 s`).
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** (`11/11` tests in `0.248 s`, covering local browser, ViewModel connect/navigate/transfer, cancel & recovery, appearance persistence, exact dark/light HEX tokens, error mapping, independent Mac/Android navigation histories & breadcrumbs, stale-async discard, multi-selection & focus, Mac favorites/mounted volumes, drag payload validation/stale session rejection/batch/folder drops/collision protection/deduplication).

---

## Known Limitations & Pending Tests

1. **Android-to-External-Finder drag-and-drop:** **PENDING** (requires AppKit `NSDraggingSource` + `NSFilePromiseProvider`; intentionally not simulated via SwiftUI `.onDrag`).
2. **Download cancellation native timeout (`~60 s`):** `libmtp` `ptp_usb_control_cancel_request` waits ~60s on MediaTek Android and requires `recoverSession`; UI updates immediately to `Cancelling…` while keeping the window responsive.
3. **Interactive GUI verification & screenshots:** Blocked in automated terminal by macOS TCC (Screen Recording & Accessibility permissions); pending user interactive testing & screenshots.
4. **Full `Xcode.app` & signing identity:** Not required for current SwiftPM `.app` builds; needed later for `.xcodeproj`/DMG distribution.

## Current Blockers

- **NONE** for USB core, M2-A completion, or W1 preparation. (Interactive GUI verification and screenshots require manual user execution/capture.)

---

## Dependency & Licensing Considerations

- Development dependencies (`libmtp 1.1.23`, `libusb 1.0.30` `LGPL-2.1-or-later`; `pkgconf 3.0.11` `ISC`) remain Homebrew dev-only.
- Future standalone DMG packaging must bundle `libmtp.9.dylib` and `libusb-1.0.0.dylib` in `Contents/Frameworks/`, rewrite `/opt/homebrew/opt/...` paths via `install_name_tool` to `@rpath`, code-sign, and include LGPL-2.1 notices.

---

## Wi-Fi W1 Readiness & Next Authorized Tasks

- **W1 Implementation Status:** **NOT STARTED** (`PROTOCOL.md` v1.0 and `Shared/WIFI_V1_FIXTURES.json` synchronized and reviewed; USB remains independent of Wi-Fi).
- **Immediate Next Step:** Complete M1-C / M2-A interactive GUI verification (Finder-like navigation, multi-select, internal & Finder-to-Android drag-and-drop, Light/Dark screenshots), add remaining Phase 1 file-management UI or AppKit `NSFilePromiseProvider` if desired, and proceed to isolated **Wi-Fi W1** (`_droidbridge._tcp.local.` DNS-SD, Keychain ECDSA P-256 + `spki` pin, TLS 1.3/1.2 HTTP/1.1 server, QR invite & `POST /v1/pair`).
