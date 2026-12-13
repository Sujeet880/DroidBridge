# DroidBridge macOS — M1-B: Native USB/MTP Transfer Proof of Concept & Validation Report

- **Milestone:** M1-B — Native USB/MTP Transfer Proof of Concept
- **Date:** 2026-12-13
- **Branch:** `dev/macos`
- **Status:** COMPLETE (all automated unit tests, USB debugging-OFF MTP connectivity, integrity-verified transfers, folder operations, upload/download cancellation lifecycle, post-cancel `recoverSession`, idle physical USB disconnect/reconnect/recovery, and **mid-upload & mid-download physical USB cable disconnect/reconnect/recovery** PASSED)

---

## 1. Architecture Notes (`macOS/DroidBridgeCore/`)

The Swift Package Manager module `DroidBridgeCore` (`arm64`, `swift-tools-version: 6.0`) isolates all `libmtp` / `libusb` C state behind a transport-neutral Swift boundary so future Phase 2 Wi-Fi transports can implement the same protocols without exposing C pointers or MTP handles to UI code:

```text
macOS/DroidBridgeCore/
├── Package.swift
├── run_tests.sh
├── Sources/
│   ├── CMTPBridge/
│   │   ├── include/CMTPBridge.h          # Opaque C API (no <libmtp.h> exposed to Swift)
│   │   └── CMTPBridge.c                  # libmtp 1.1.23 wrapper, atomic cancel flag, error extraction
│   ├── DroidBridgeTransfer/
│   │   ├── Models.swift                  # Opaque IDs, DeviceInfo, StorageInfo, RemoteItem, Progress, Errors, Token
│   │   ├── TransferEngine.swift          # TransferEngine & DeviceSession protocols
│   │   ├── RecursiveTransfer.swift       # CollisionResolver + recursive directory upload/download
│   │   └── USBMTPTransferEngine.swift    # Serial session ownership, retry/backoff, libmtp bridge
│   └── MTPProbeCLI/
│       └── main.swift                    # CLI harness for hardware validation & disconnect recovery
└── Tests/
    └── DroidBridgeTransferTests/
        └── TransferEngineTests.swift     # Swift Testing unit suite (mocked, isolated from hardware)
```

### Key Reliability & Concurrency Decisions

1. **Transport-neutral opaque identifiers:** `DeviceID`, `StorageID`, and `RemoteItemID` wrap opaque strings (`mtp:<storage>:<object>` inside `USBMTPTransferEngine`), keeping `uint32_t` MTP handles out of upper layers and avoiding mounted-filesystem path assumptions.
2. **Single-owner session registry & serialized I/O:** `USBMTPTransferEngine` permits at most one active `USBMTPDeviceSession` on the USB bus (`deviceBusy` is returned on duplicate open attempts) and skips `LIBMTP_Detect_Raw_Devices` while a session owns the device. Every blocking `libmtp` call inside `USBMTPDeviceSession` runs on a dedicated serial `DispatchQueue` (`qos: .userInitiated`), never on Swift's cooperative pool or main thread.
3. **Lock-free cooperative cancellation:** `TransferCancellationToken` triggers `CancelFlagBox` (`db_mtp_cancel_flag_t` with C11 `atomic_bool`) from any caller thread immediately without waiting behind the serial I/O queue. `CancelFlagBox` is ARC-managed across the token and transfer block so native memory cannot be freed while `libmtp`'s progress callback is active.
4. **Root parent handle compatibility:** On Android `MtpServer`, `LIBMTP_Create_Folder` and `LIBMTP_Send_File_From_File` require `LIBMTP_FILES_AND_FOLDERS_ROOT` (`0xffffffff`) when targeting storage root; passing `0` fails with `PTP Layer error 2009: Invalid Object Handle`.
5. **Collision safety & staging:** `CollisionPolicy.default` is `.fail`. Downloads write to a staging file (`.droidbridge-part-<UUID>`) and promote via `moveItem`/`replaceItemAt` only after `DB_MTP_OK`; cancelled or failed downloads delete the staging file.
6. **Retry/backoff, physical disconnect detection & post-cancel recovery:** `openSession` uses `RetryPolicy` (4 attempts, `0.4s -> 0.8s -> 1.6s -> 3.0s`) for transient `PTP_ERROR_IO` re-enumeration windows, while never retrying destructive operations or uploads after partial progress. In `CMTPBridge.c`, `extract_session_error` calls `LIBMTP_Check_Specific_Device(bus, dev)` on generic failures so physical cable removal transitions `SessionState` to `.disconnected` and throws `TransferError.deviceDisconnected`. Mid-transfer `downloadFile` cancellation immediately emits `.cancellationRequested` / `.cancelling` to progress handlers while `libmtp` completes its native abort, transitions `SessionState` to `.recoveryRequired` (rejecting new operations with `sessionRecoveryRequired`), emits `.cancelled` only after native cleanup finishes, and recovers cleanly via `USBMTPTransferEngine.recoverSession(closing:)`.

---

## 2. Reproducible Build & Test Instructions

Built with Apple Command Line Tools (`Swift 6.3.3`, `Apple clang 21.0.0`, `MacOSX.sdk`) without requiring full `Xcode.app`:

```bash
# Build native arm64 package & run isolated Swift Testing unit suite (8 tests):
./macOS/DroidBridgeCore/run_tests.sh

# Basic hardware probe:
./macOS/DroidBridgeCore/.build/arm64-apple-macosx/debug/mtp-probe-cli probe

# Full physical-device transfer, SHA-256, recursive folder & cancellation suite:
./macOS/DroidBridgeCore/.build/arm64-apple-macosx/debug/mtp-probe-cli validate-all

# Physical cable unplug / reconnect / recovery watcher (idle, mid-upload, mid-download):
./macOS/DroidBridgeCore/.build/arm64-apple-macosx/debug/mtp-probe-cli watch-disconnect-reconnect
./macOS/DroidBridgeCore/.build/arm64-apple-macosx/debug/mtp-probe-cli watch-mid-upload-disconnect 2000
./macOS/DroidBridgeCore/.build/arm64-apple-macosx/debug/mtp-probe-cli watch-mid-download-disconnect 2500
```

Binary verification:
- `macOS/DroidBridgeCore/.build/arm64-apple-macosx/debug/mtp-probe-cli`: `Mach-O 64-bit executable arm64` (`otool -L` links `IOKit.framework`, `/opt/homebrew/opt/libmtp/lib/libmtp.9.dylib`, `CryptoKit.framework`, `Foundation.framework`, Swift runtime).

---

## 3. Automated Unit Tests (Isolated from Hardware)

Executed via `./macOS/DroidBridgeCore/run_tests.sh`:

- **Passed (9/9 in 0.006s):**
  1. `Transport-neutral identifiers and models preserve equality and Codable round-trip`
  2. `TransferProgress computes percentage, clamping, zero-byte completion, and MiB/s`
  3. `CollisionPolicy defaults to fail and handles skip, rename, and overwrite safely`
  4. `TransferCancellationToken notifies hooks immediately and is idempotent`
  5. `RetryPolicy enforces bounded exponential backoff`
  6. `Session state transitions handle non-empty deletion, disconnect, and closed errors` (including `.recoveryRequired` -> `sessionRecoveryRequired`)
  7. `Recursive folder upload and download preserve structure and bytes on mock session`
  8. `USBMTPTransferEngine rejects invalid device identifiers cleanly`
  9. `TransferState models cancellationRequested, cancelling, recoveryRequired, and cancelled distinctly`
- **Failed:** 0
- **Blocked:** 0
- **Not tested:** 0

---

## 4. Physical Hardware Validation Results

### Test Environment & USB Debugging-OFF Verification

- **Device:** `INFINIX` `Infinix X6871` (`Infinix GT 20 Pro`, Device Version `1.0`)
- **USB Hardware (`ioreg -p IOUSB -l -w 0`):** `idVendor = 0x0e8d`, `idProduct = 0x2008` (`MediaTek Inc MT65xx/67xx (MTP mode)`), High-Speed USB `480 Mbps`
- **USB Debugging-OFF Evidence:** `ioreg` confirmed only `MTP@0` (`bInterfaceClass = 6`, `bInterfaceSubClass = 1`, `bInterfaceProtocol = 1`, `kUSBString = "MTP"`) was exposed; the `ADB Interface` (`255/66/1`) observed in M1-A (`0e8d:201d`) was completely absent. No ADB or Android companion app was used.

### Hardware Test Matrix (`mtp-probe-cli validate-all`)

| Test | Status | Observed Evidence |
| --- | --- | --- |
| USB debugging OFF MTP access | PASS | `0e8d:2008` pure MTP interface (`6/1/1`), no ADB interface |
| Storage enumeration | PASS | `Internal shared storage` (`mtp-storage:0x00010001`), `224.78 GiB` total |
| Three-session repeatability | PASS | Sessions `#1/3`, `#2/3`, `#3/3` opened, enumerated storage, and closed cleanly |
| Single-owner session enforcement | PASS | Duplicate `openSession` rejected with `deviceBusy` |
| Create isolated folder | PASS | Created `DroidBridge_M1B_Test_1797178405` at storage root |
| Small file upload / metadata / download / SHA-256 | PASS | `64 B` verified (`85f1daaccef20b2359b86cb2cc8277178016fffe102e0318caf7f46b05415167`) |
| Local & remote collision handling (`.fail`) | PASS | Both rejected with `destinationAlreadyExists`, existing files preserved |
| Empty (0-byte) file round-trip | PASS | Uploaded, downloaded, and SHA-256 verified |
| Binary file round-trip & SHA-256 | PASS | `256 KiB` deterministic binary verified |
| Filename with spaces | PASS | `file with spaces 01.txt` round-trip & SHA-256 verified |
| Unicode filename | PASS | `नमस्ते_DroidBridge_🚀.txt` round-trip & SHA-256 verified |
| 100 MiB upload + progress + throughput | PASS | `3.44 s`, `29.05 MiB/s`, `6405` progress callbacks |
| 100 MiB download + progress + SHA-256 + throughput | PASS | `3.50 s`, `28.53 MiB/s`, `6404` progress callbacks, SHA-256 `3a489d6c...9272` match |
| Rename file | PASS | Renamed to `renamed_hello.txt` and verified via metadata |
| Delete file & empty folder | PASS | Verified absent after deletion |
| Recursive folder upload | PASS | `3` folders, `3` nested files |
| Recursive folder download & SHA-256 | PASS | `3` folders, `3` files, all nested SHA-256 checksums matched |
| Upload cancellation (mid-transfer) | PASS | Cancelled at ~25% (`1606` progress events), immediate `cancellationRequested`/`cancelling`, cleaned partial object; subsequent upload on **same** session succeeded |
| Download cancellation (mid-transfer) | PASS | Cancelled at ~25% (`1607` progress events), immediate `cancellationRequested`/`cancelling`, `.droidbridge-part-*` deleted (`targetExists=false`), session entered `recoveryRequired` & rejected new ops with `sessionRecoveryRequired` |
| Post-cancel `recoverSession` & recovery transfer | PASS | `USBMTPTransferEngine.recoverSession` re-opened session, re-resolved folder handle by name, uploaded & deleted recovery file |
| Isolated test artifact cleanup | PASS | `DroidBridge_M1B_Test_1797179175` removed recursively (`remaining=false`); final `probe` confirmed `19 folder(s), 1 file(s)` at root |
| Physical USB cable disconnect (unplug) | PASS | `watch-disconnect-reconnect` detected physical cable removal as `deviceDisconnected` with `sessionState=disconnected` |
| Physical USB cable reconnect (replug) | PASS | Re-enumerated `Infinix GT 20 Pro`, retried cleanly through Android MTP storage init, enumerated `Internal shared storage` |
| Post-reconnect recovery transfer & SHA-256 | PASS | Uploaded, downloaded, SHA-256 verified, and deleted `droidbridge_phys_recovery.txt` cleanly |
| Mid-upload physical cable disconnect | PASS | Unplugged at `960 MiB / 2000 MiB` (`48.0%`), mapped to `deviceDisconnected` (`sessionState=disconnected`), Android rolled back incomplete upload (`[]`), reconnected, cleaned test folder, recovery SHA-256 `067a155c...3adb08` verified |
| Mid-download physical cable disconnect | PASS | Unplugged at `320 MiB / 2500 MiB` (`12.8%`), mapped to `deviceDisconnected` (`sessionState=disconnected`), `targetExists=false`, `stagingLeft=false`, reconnected, cleaned test folder, recovery SHA-256 `9135d9a7...29f1` verified |

---

## 5. Distribution & Licensing Considerations (Future DMG Packaging)

1. **Runtime library bundling:** Copy `libmtp.9.dylib` and `libusb-1.0.0.dylib` (from Homebrew development installs) into `DroidBridge.app/Contents/Frameworks/`.
2. **Runtime search paths (`@rpath`):** Rewrite hardcoded `/opt/homebrew/opt/...` install names in `libmtp.9.dylib`, `libusb-1.0.0.dylib`, and the app binary using `install_name_tool` to `@rpath/...` / `@loader_path/...` so end users do not install Homebrew.
3. **Transitive dependencies:** `libmtp.9.dylib` links `/usr/lib/libiconv.2.dylib` and `/usr/lib/libSystem.B.dylib` (macOS system libraries); `libusb-1.0.0.dylib` links `IOKit`, `CoreFoundation`, `Security`, `libobjc.A.dylib`, and `libSystem.B.dylib` (all macOS system frameworks/libraries).
4. **Code signing & entitlements:** Add `@executable_path/../Frameworks` runpath and sign bundled dylibs and app bundle with an appropriate identity (ad-hoc for local personal builds; Developer ID + Hardened Runtime / USB entitlements if distributed outside local machine).
5. **LGPL-2.1-or-later compliance:** Keep `libmtp` (`1.1.23`) and `libusb` (`1.0.30`) dynamically linked, include LGPL-2.1 license texts and copyright notices in the app/DMG, and preserve end-user ability to replace/relink those shared libraries per LGPL-2.1 Section 6.

---

## 6. Known Limitations & Recommended Next Step

1. **Download cancellation latency on MediaTek Android (`~61s`):** When `libmtp`'s `LIBMTP_Get_File_To_File` is cancelled via progress callback, `libmtp` sends `ptp_usb_control_cancel_request` (`bRequest 0x64`) with its default 60s USB timeout; this Android device stalls/ignores that control request until timeout and leaves the bulk-IN pipe out-of-sync (`CloseSession` also waits 60s), requiring session teardown and USB reset (`Attempt to reset device`) before resuming.
2. **Physical cable unplug/replug (idle & mid-transfer):** Both idle and mid-transfer (`mid-upload` + `mid-download`) physical cable disconnect/reconnect/recovery tests **PASSED**.
3. **Single-device coverage:** Verified on Infinix GT 20 Pro (`0e8d:2008`); additional Android OEMs (Samsung, Pixel, Xiaomi) remain for later verification.
4. **Completed:** All M1-B physical hardware verification gates are complete. Proceed with **M1-C** (native SwiftUI application verification).
