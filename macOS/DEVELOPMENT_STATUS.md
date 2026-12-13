# DroidBridge — macOS Development Status

- **Current Phase & Milestone:** Phase 1 — **M1-B COMPLETE** (all USB/MTP transfer, integrity, cancellation, and physical disconnect/reconnect/mid-transfer tests passed); **M1-C PARTIAL** (native SwiftUI `DroidBridge.app` built, signed, launched onscreen with Production UI/UX v1.0; interactive GUI transfer & screenshots pending user verification). Phase 2 Wi-Fi W1 **Not Started**.
- **Active Branch:** `dev/macos`
- **Last Synchronized Protocol Baseline:** `9a1a93d51e200339f1c5929f5fe6badea790cf06` (`Docs/PROTOCOL.md` v1.0 — `APPROVED FOR IMPLEMENTATION`)
- **Cross-Platform Context:** Reviewed `origin/dev/android:Android/DEVELOPMENT_STATUS.md` (M2-C Complete on `dev/android`; Android W1 & production design system commits observed on `origin/dev/android`).

---

## Completed Capabilities (`macOS/`)

- **M1-A (`90c21e8`):** macOS ARM64 environment audit, `libmtp 1.1.23` / `libusb 1.0.30` / `pkgconf 3.0.11`, native C probe, physical MTP connectivity.
- **M1-B (COMPLETE):**
  - Transport-neutral Swift/C engine (`macOS/DroidBridgeCore/`) with opaque IDs, single-owner serial `DispatchQueue`, C11 atomic cancellation, `RetryPolicy`, `recoverSession(closing:)`, and `LIBMTP_Check_Specific_Device` disconnect detection.
  - CLI validation harness (`mtp-probe-cli`) verifying `probe`, `validate-all`, `watch-disconnect-reconnect`, `watch-mid-upload-disconnect`, and `watch-mid-download-disconnect`.
- **M1-C Foundation (`macOS/DroidBridgeApp/`):**
  - Native SwiftUI/AppKit macOS application bundle (`com.droidbridge.macos`, `arm64`, ad-hoc signed, built with Command Line Tools without requiring full Xcode).
  - Centralized Production UI/UX v1.0 design system (`DroidBridgeTheme.swift`) adopting all exact dark tokens (`#191B18` background, `#282B24` surface, `#C2CB9C` sage-green accent, `#EEEBDD` ivory text, etc.) and approved light palette (`#F4F3EB`, `#505E38`, etc.) with live Dark (default) / System / Light switching in compact `SettingsView`.
  - Dual-pane Finder-inspired Mac & Android file browsers, IOKit `IOUSBHostDevice` attach/detach monitor, `UserFacingErrorMapper` (no raw MTP diagnostics exposed), and full transfer/cancellation/recovery bar.

---

## Physical Hardware Test Results (`Infinix GT 20 Pro` / `X6871`)

- **USB Debugging OFF:** **PASS** (`0e8d:2008`, `MTP@0` `6/1/1`, `ADB Interface` absent).
- **Storage, Browsing & File Transfers (`100 MiB`, `0 B`, Binary, Spaces, Unicode, Recursive Folders):** **PASS** (SHA-256 verified).
- **Measured Performance (`100 MiB`):** Upload `3.44 s` (`29.05 MiB/s`, `6405` callbacks); Download `3.50 s` (`28.53 MiB/s`, `6404` callbacks).
- **Upload & Download Cancellation Lifecycle:** **PASS** (`cancellationRequested` -> `cancelling` -> `recoveryRequired` -> `cancelled`, `recoverSession` recovery verified).
- **Physical Idle Disconnect / Reconnect / Recovery:** **PASS**.
- **Physical Mid-Upload Disconnect (`48.0%` of `2000 MiB`):** **PASS** (`deviceDisconnected`, `sessionState=disconnected`, rollback `[]`, recovery SHA-256 `067a155c...3adb08` verified).
- **Physical Mid-Download Disconnect (`12.8%` of `2500 MiB`):** **PASS** (`deviceDisconnected`, `sessionState=disconnected`, `targetExists=false`, `stagingLeft=false`, cleanup + recovery SHA-256 `9135d9a7...29f1` verified).
- **Native GUI Application (`DroidBridge.app`):** Built & launched onscreen (`PID 7219`); interactive GUI upload/download (`macOS/DroidBridgeApp/build/gui_test/downloaded/` currently empty) and Dark/Light screenshots **PENDING** user verification.

---

## Automated Test Results (Isolated from Hardware)

- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** (`9/9` tests in `0.007 s`).
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** (`6/6` tests in `0.089 s`, covering local browser, ViewModel connect/navigate/upload/download, immediate `.cancelling` & `.recoveryRequired`, `AppearancePreference` persistence defaulting to `.dark`, exact dark/light HEX token verification, and `UserFacingErrorMapper`).

---

## Known Limitations & Pending Tests

1. **Download cancellation native timeout (`~60 s`):** `libmtp` `ptp_usb_control_cancel_request` waits ~60s on MediaTek Android and requires `recoverSession`; UI updates immediately to `Cancelling…` while keeping the window responsive.
2. **Dark `tertiaryText` (`#858A7E`) contrast:** Measures `4.06:1` against `#282B24` (below 4.5:1 for small text); mitigated by using `secondaryText` (`#B0B2A6`, `6.68:1`) for all essential labels/metadata and reserving `tertiaryText` for non-essential icons.
3. **Interactive GUI verification & screenshots:** Blocked in automated terminal by macOS TCC (Screen Recording & Accessibility permissions); pending user interactive testing & screenshots.
4. **Full `Xcode.app` & signing identity:** Not required for current SwiftPM `.app` builds; needed later for `.xcodeproj`/DMG distribution.

## Current Blockers

- **NONE** for USB core or W1 preparation. (Interactive GUI upload/download verification and screenshots require manual user execution/capture.)

---

## Dependency & Licensing Considerations

- Development dependencies (`libmtp 1.1.23`, `libusb 1.0.30` `LGPL-2.1-or-later`; `pkgconf 3.0.11` `ISC`) remain Homebrew dev-only.
- Future standalone DMG packaging must bundle `libmtp.9.dylib` and `libusb-1.0.0.dylib` in `Contents/Frameworks/`, rewrite `/opt/homebrew/opt/...` paths via `install_name_tool` to `@rpath`, code-sign, and include LGPL-2.1 notices.

---

## Wi-Fi W1 Readiness & Next Authorized Tasks

- **W1 Implementation Status:** **NOT STARTED** (`PROTOCOL.md` v1.0 and `Shared/WIFI_V1_FIXTURES.json` synchronized and reviewed; USB remains independent of Wi-Fi).
- **Immediate Next Step:** Complete M1-C interactive GUI verification & Dark/Light screenshots, then either expand Phase 1 desktop file management (create folder, rename, delete with confirmation, multi-select, drag-and-drop) or begin isolated **W1 Discovery & Secure Pairing** (`_droidbridge._tcp.local.` DNS-SD, Keychain ECDSA P-256 + `spki` pin, TLS 1.3/1.2 HTTP/1.1 server, QR invite & `POST /v1/pair`).
