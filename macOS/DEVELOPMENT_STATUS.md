# DroidBridge — macOS Development Status

- **Current Phase & Milestone:** Phase 1 (M1-B USB/MTP Transfer Engine — **Substantially Verified / Partial** pending optional mid-transfer cable-unplug test; ready for M1-C SwiftUI shell) & Phase 2 Readiness (Synchronized with Wi-Fi Protocol v1.0; W1 **Not Started**)
- **Active Branch:** `dev/macos`
- **Last Verified Local Commit Before Status Update:** `7fec1f81f1a66d99e89be949728d7d4ec371c9aa` (merge of `origin/main` protocol baseline onto published M1-B checkpoint `ed6b3bd`)
- **Approved Protocol Baseline:** `Docs/PROTOCOL.md` v1.0 (`APPROVED FOR IMPLEMENTATION`, baseline commit `9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Cross-Platform Context:** Reviewed `origin/dev/android:Android/DEVELOPMENT_STATUS.md` (M2-C Complete on `dev/android`, awaiting W1 implementation over `OkHttp` + `NsdManager` + `AndroidKeyStore`).

---

## Completed Capabilities (`macOS/`)

- **M1-A (`90c21e8`):** macOS ARM64 environment audit, `libmtp 1.1.23` / `libusb 1.0.30` / `pkgconf 3.0.11` verification, native C probe (`macOS/Diagnostics/mtp_probe.c`), physical MTP connectivity (`Infinix X6871`).
- **M1-B (`ed6b3bd` + reliability & cancellation refinements in `macOS/DroidBridgeCore/`):**
  - Transport-neutral Swift abstraction (`TransferEngine`, `DeviceSession`, opaque `DeviceID` / `StorageID` / `RemoteItemID`, `TransferCapabilities`, `TransferProgress`, `TransferError`, `CollisionPolicy` defaulting to `.fail`, `TransferCancellationToken`).
  - Minimal C bridge (`CMTPBridge`) wrapping `libmtp 1.1.23` with C11 atomic cancellation flag, `LIBMTP_FILES_AND_FOLDERS_ROOT` root-parent compatibility, and `LIBMTP_Check_Specific_Device` physical disconnect detection.
  - Serialized single-owner `USBMTPDeviceSession` on a dedicated `DispatchQueue`, `RetryPolicy` (4 attempts, `0.4s -> 0.8s -> 1.6s -> 3.0s` exponential backoff), `recoverSession(closing:)` async recovery, and immediate `cancellationRequested` / `cancelling` progress emission before native abort finishes.
  - CLI validation harness (`mtp-probe-cli`) supporting `probe`, `validate-all`, and `watch-disconnect-reconnect`.

---

## Physical Hardware Test Results (`Infinix GT 20 Pro` / `X6871`)

- **USB Debugging OFF:** **PASS** (`idVendor=0x0e8d`, `idProduct=0x2008`, `MTP@0` `6/1/1`, `ADB Interface` absent; no ADB or companion app used).
- **Storage & Browsing:** **PASS** (`Internal shared storage`, `224.78 GiB` total, root + nested `level1/level2` enumeration).
- **File Transfers & Integrity:** **PASS** (small text `64 B`, `0 B` empty file, `256 KiB` binary, spaces filename, Unicode filename `नमस्ते_DroidBridge_🚀.txt`, `100 MiB` upload & download with SHA-256 verification).
- **Recursive Folder Transfer:** **PASS** (`3` folders, `3` nested files uploaded & downloaded with SHA-256 verification).
- **Folder & File Management:** **PASS** (create folder, rename, delete file/empty folder, local & remote `.fail` collision protection).
- **Cancellation & Recovery:**
  - **Upload Cancellation:** **PASS** (cancelled at ~25%, `1606` events, immediate `cancellationRequested`/`cancelling`, cleaned partial remote object, same-session upload/delete succeeded).
  - **Download Cancellation:** **PASS** (cancelled at ~25%, `1607` events, immediate `cancellationRequested`/`cancelling`, `.droidbridge-part-*` staging deleted, transitioned session to `recoveryRequired`, rejected new operation with `sessionRecoveryRequired`, `recoverSession` reconnected & succeeded).
- **Three-Session Repeatability:** **PASS** (`3/3` consecutive open/enumerate/close cycles).
- **Physical USB Disconnect / Reconnect / Recovery:** **PASS** (physical cable unplug detected as `deviceDisconnected` with `sessionState=disconnected`; physical replug cleanly retried through Android MTP storage initialization, enumerated `Internal shared storage`, and completed upload/download/SHA-256/cleanup).
- **Mid-Transfer Physical Cable Disconnect:** **NOT TESTED** (not executed interactively during an active `~3.4 s` stream).

### Measured Transfer Performance (100 MiB Payload over USB High-Speed)

- **Upload:** `3.44 s` (`29.05 MiB/s`, `6405` progress callbacks)
- **Download:** `3.50 s` (`28.53 MiB/s`, `6404` progress callbacks, SHA-256 verified)

---

## Automated Test Results (Isolated from Hardware)

- **Command:** `./macOS/DroidBridgeCore/run_tests.sh`
- **Result:** **PASS** (`9/9` Swift Testing unit tests passed in `0.006 s` on `arm64`, covering models, `TransferProgress`, `CollisionPolicy`/resolver, `TransferCancellationToken`, `RetryPolicy`, `SessionState` including `.recoveryRequired`, cancellation lifecycle states, recursive mock transfer, and invalid device ID handling).

---

## Known Limitations & Pending Acceptance Tests

1. **Download cancellation native timeout (`~60 s`):** On the tested MediaTek Android responder, `libmtp`'s `ptp_usb_control_cancel_request` waits for `libmtp`'s 60s USB control timeout and leaves the bulk-IN stream desynchronized until session close/USB reset (`recoveryRequired` -> `recoverSession`). Application UI state updates immediately to `cancelling`, and `cancelled` is emitted only after native cleanup finishes.
2. **Full `Xcode.app` & signing identity absent:** Command Line Tools (`Swift 6.3.3`) handle `DroidBridgeCore` CLI & unit builds; full `Xcode.app` will be needed for `.xcodeproj` / SwiftUI `.app` bundling and DMG distribution.
3. **Pending tests:** Mid-transfer physical USB cable disconnect; multi-OEM Android testing (Samsung, Pixel, Xiaomi); all Phase 2 W1–W4 Wi-Fi tests (`NOT STARTED`).

## Current Blockers

- **NONE** for core USB/MTP engine or W1 preparation. (Installing full `Xcode.app` is a future prerequisite for SwiftUI `.app`/DMG packaging.)

---

## Dependency & Licensing Considerations

- Development dependencies (`libmtp 1.1.23`, `libusb 1.0.30` under `LGPL-2.1-or-later`; `pkgconf 3.0.11` under `ISC`) remain Homebrew dev-only.
- Future standalone `.app`/DMG packaging must bundle `libmtp.9.dylib` and `libusb-1.0.0.dylib` inside `Contents/Frameworks/`, rewrite `/opt/homebrew/opt/...` install names to `@rpath`/`@loader_path`, code-sign, and comply with LGPL-2.1 dynamic-linking & notice requirements.

---

## Wi-Fi W1 Readiness & Next Authorized Tasks

- **W1 Implementation Status:** **NOT STARTED** (`PROTOCOL.md` v1.0 and `Shared/WIFI_V1_FIXTURES.json` synchronized and reviewed; USB remains independent of Wi-Fi).
- **Immediate USB Priority:** Optional mid-transfer physical disconnect test or M1-C SwiftUI dual-pane USB desktop shell (once `Xcode.app` is available).
- **Next Authorized Wi-Fi Task (W1 — Discovery and Secure Pairing, isolated from USB/MTP):**
  1. Implement persistent macOS installation UUIDv4 and Keychain-backed ECDSA P-256 TLS identity + self-signed leaf certificate with lowercase 64-hex SHA-256 `spki` pin.
  2. Advertise `_droidbridge._tcp.local.` via DNS-SD (`NWListener`/Bonjour) on an ephemeral port with TXT records `v=1`, `id`, `name` (IPv4 + IPv6 link-local scope).
  3. Stand up a maintained HTTPS/HTTP 1.1 server supporting TLS 1.3 and TLS 1.2 (`ECDHE_ECDSA` + `AES-GCM`), 120s single-use in-memory invite tokens, QR payload generation, `POST /v1/pair` (60s user confirmation), 32-byte bearer token issuance/SHA-256 digest verification, `GET /v1/info`, `DELETE /v1/pairing`, rate limiting, and W1 security rejection tests.
