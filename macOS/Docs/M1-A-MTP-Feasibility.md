# DroidBridge macOS — M1-A: Environment Audit & Physical USB/MTP Feasibility Report

- **Milestone:** M1-A — Environment Audit & Physical USB/MTP Connectivity
- **Date:** 2026-12-13
- **Branch:** `dev/macos`
- **Status:** COMPLETE

---

## 1. Environment Audit

| Component | Observed Value | Status / Notes |
| --- | --- | --- |
| Machine | MacBook Air (`MacBookAir10,1`) | Verified |
| Architecture | `arm64` | Native Apple Silicon |
| macOS | `26.5.2` (Build `25F84`) | Verified |
| Developer Directory | `/Library/Developer/CommandLineTools` | Command Line Tools active |
| Full `Xcode.app` | Not installed (`xcodebuild` unavailable) | Sufficient for M1-A C/Swift CLI checks; full Xcode required later for `.xcodeproj` / SwiftUI / DMG phases |
| Swift | Apple Swift `6.3.3` (`arm64-apple-macosx26.0`) | Verified (`swiftc -target arm64-apple-macosx26.0 -parse` passes) |
| C Compiler | Apple `clang 21.0.0` (`arm64-apple-darwin25.5.0`) | Verified |
| macOS SDK | `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk` | Verified |
| Homebrew | `7.0.17` at `/opt/homebrew` | Development-only dependency manager |
| Disk Space | `147 GiB` available (`228 GiB` total on `/System/Volumes/Data`) | Sufficient |
| Memory | `8 GiB` (`8589934592` bytes) | Sufficient |
| Code Signing | `0` valid identities (`security find-identity -v -p codesigning`) | Local ad-hoc signing only; Developer ID / personal cert not configured |

---

## 2. Selected USB/MTP Backend & Dependencies

- **Selected Backend:** `libmtp` (`1.1.23`) over `libusb` (`1.0.30`), to be bridged into Swift via a minimal C interoperability layer (`Swift` -> `C` wrapper -> `libmtp`).
- **Installed Development Packages (via Homebrew):**
  - `libmtp` `1.1.23` — License: `LGPL-2.1-or-later`
  - `libusb` `1.0.30` — License: `LGPL-2.1-or-later`
  - `pkgconf` `3.0.11` — License: `ISC` (build-time metadata tool only)

### Native ARM64 & Dynamic Linking Verification

- `/opt/homebrew/opt/libmtp/lib/libmtp.dylib`: `Mach-O 64-bit dynamically linked shared library arm64` (non-fat `arm64`)
  - Links against `/opt/homebrew/opt/libmtp/lib/libmtp.9.dylib`, `/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib`, `/usr/lib/libiconv.2.dylib`, `/usr/lib/libSystem.B.dylib`.
- `/opt/homebrew/opt/libusb/lib/libusb-1.0.dylib`: `Mach-O 64-bit dynamically linked shared library arm64` (non-fat `arm64`)
  - Links against `IOKit.framework`, `CoreFoundation.framework`, `Security.framework`, `/usr/lib/libobjc.A.dylib`, `/usr/lib/libSystem.B.dylib`.
- `pkg-config --cflags --libs libmtp`:
  ```text
  -I/opt/homebrew/Cellar/libmtp/1.1.23/include -framework IOKit -I/opt/homebrew/Cellar/libusb/1.0.30/include/libusb-1.0 -L/opt/homebrew/Cellar/libmtp/1.1.23/lib -lmtp
  ```

### Licensing & Standalone DMG Redistribution Considerations

1. **No Homebrew requirement for end users:** Homebrew is used for development only. The standalone `DroidBridge.app` / DMG must **not** depend on `/opt/homebrew/...` paths at runtime.
2. **Dynamic bundling & `install_name_tool`:** Both `libmtp.9.dylib` and `libusb-1.0.0.dylib` currently encode absolute `/opt/homebrew/opt/...` install names. During app packaging, copy both `.dylib` files into `DroidBridge.app/Contents/Frameworks/` and rewrite install names/dependencies to `@rpath` / `@loader_path`, then re-sign.
3. **LGPL-2.1-or-later obligations:** Keep `libmtp` and `libusb` dynamically linked (avoid static `.a` linking unless releasing relinkable object files / compatible source), bundle the LGPL-2.1 license text and copyright notices inside the app/DMG, and preserve end-user ability to replace/relink those shared libraries per LGPL-2.1 Section 6.

---

## 3. Native Diagnostic Probe & Reproducible Build

- **Source:** [macOS/Diagnostics/mtp_probe.c](../Diagnostics/mtp_probe.c)
- **Build script:** [macOS/Diagnostics/build_mtp_probe.sh](../Diagnostics/build_mtp_probe.sh)
- **Output binary (gitignored):** `macOS/Diagnostics/build/mtp-probe`

Exact build command executed:

```bash
clang -arch arm64 -Wall -Wextra -Werror -O2 \
  -I/opt/homebrew/Cellar/libmtp/1.1.23/include -framework IOKit \
  -I/opt/homebrew/Cellar/libusb/1.0.30/include/libusb-1.0 \
  /Users/dolly/Desktop/Work/DroidBridge/macOS/Diagnostics/mtp_probe.c \
  -L/opt/homebrew/Cellar/libmtp/1.1.23/lib -lmtp \
  -o /Users/dolly/Desktop/Work/DroidBridge/macOS/Diagnostics/build/mtp-probe
```

Binary verification:
- `file`: `Mach-O 64-bit executable arm64`
- `lipo -info`: `Non-fat file: macOS/Diagnostics/build/mtp-probe is architecture: arm64`
- `otool -L`: links `IOKit.framework`, `/opt/homebrew/opt/libmtp/lib/libmtp.9.dylib`, `/usr/lib/libSystem.B.dylib`

---

## 4. Physical Hardware Test Results

Tested on a physical Android phone connected over USB in **File Transfer / MTP** mode (unlocked, Mac accessory prompt approved, no Android companion app installed, no ADB used).

### Device & Transport Observations

- **USB Hardware Detection (`ioreg -p IOUSB -l -w 0`):**
  - Product / Vendor: `Infinix X6871` (`INFINIX`)
  - USB IDs: `idVendor = 0x0e8d` (`3725`, MediaTek Inc), `idProduct = 0x201d` (`8221`)
  - Link Speed: High-Speed USB (`480 Mbps`, `bcdUSB = 0x0200`)
  - USB Interfaces exposed by device:
    - Interface 0 (`MTP`): `bInterfaceClass = 6` (Still Image / PTP-MTP), `bInterfaceSubClass = 1`, `bInterfaceProtocol = 1`, string `"MTP"`
    - Interface 1: `bInterfaceClass = 255`, `bInterfaceSubClass = 66`, `bInterfaceProtocol = 1`, string `"ADB Interface"` (Note: USB debugging happened to be enabled on the test phone's composite descriptor, but DroidBridge communicated strictly over MTP and never opened or used ADB.)
- **Competing Processes:** `/System/Library/Image Capture/Support/icdd` was running normally; `ptpcamerad` did not block `mtp-probe` during testing.
- **`mtp-detect` Diagnostic:** Exited `0` (detected `0e8d:201d`, recognized `MTP` interface, vendor extensions `microsoft.com: 1.0; android.com: 1.0;`, 64-bit object IDs).
- **Native `mtp-probe` Diagnostic:** Exited `0`.
  - Session opened via `LIBMTP_Open_Raw_Device_Uncached`
  - Manufacturer: `INFINIX`
  - Model: `Infinix X6871`
  - Friendly Name: `Infinix GT 20 Pro`
  - Device Version: `1.0`
  - Storage #1: `id=0x00010001`, description `"Internal shared storage"`
    - Total capacity: `241,354,899,456 B` (`224.78 GiB`)
    - Free space: `120,160,825,344 B` (`111.91 GiB`) at first read (`120,159,174,656 B` on subsequent read)
  - Root directory listing (`LIBMTP_Get_Files_And_Folders` with `LIBMTP_FILES_AND_FOLDERS_ROOT`): enumerated `19` folders and `1` file (read-only; individual entry names redacted from report)
  - Session closed cleanly via `LIBMTP_Release_Device`
  - Repeatability: two consecutive `mtp-probe` runs separated by `0.5s` both succeeded with exit code `0`.

### Hardware Validation Checklist

| Check | Result | Notes |
| --- | --- | --- |
| Xcode / C compiler availability | PASS | Apple `clang 21.0.0` & `MacOSX.sdk` active (full `Xcode.app` not installed) |
| Swift compilation availability | PASS | Apple Swift `6.3.3` verified for `arm64-apple-macosx26.0` |
| Native ARM64 compatibility | PASS | `libmtp`, `libusb`, and `mtp-probe` verified `arm64` |
| `libmtp` availability | PASS | `1.1.23` |
| `libusb` availability | PASS | `1.0.30` |
| Physical Android USB detection | PASS | `INFINIX` `Infinix X6871` (`0e8d:201d`) |
| Physical MTP device detection | PASS | Detected by `mtp-detect` and `mtp-probe` |
| MTP session opening | PASS | `LIBMTP_Open_Raw_Device_Uncached` succeeded |
| Device identification | PASS | `Infinix X6871` / `Infinix GT 20 Pro` |
| Storage enumeration | PASS | `Internal shared storage` capacity & free space read |
| Root directory listing | PASS | Enumerated `19` folders and `1` file (read-only) |
| Clean session closure | PASS | `LIBMTP_Release_Device` completed; consecutive runs pass |

---

## 5. Known Limitations & Engineering Notes

1. **Transient USB reset / re-enumeration window (`PTP_ERROR_IO`):** Immediately after `mtp-detect` exited, a back-to-back `mtp-probe` invocation observed the device temporarily re-enumerating (`dev=1` -> `dev=2` -> `dev=1`) and failed once with `PTP_ERROR_IO: failed to open session` / `LIBMTP PANIC: failed to open session on second attempt`. Once settled (~4s later), `mtp-probe` succeeded consistently, and consecutive `mtp-probe` runs with a `0.5s` pause also succeeded.
   - **Design implication:** The Phase 1 transport engine must own a **single persistent MTP session** per connected device (serializing all operations through one actor/queue) and implement bounded retry with backoff if an initial open collides with USB re-enumeration or `icdd`/`ptpcamerad` probing.
2. **Full `Xcode.app` & signing identity absent:** Full `Xcode.app` will be required before building/archiving the SwiftUI `.app` bundle and DMG, and code signing currently has `0` developer identities (ad-hoc local signing only).
3. **Single device sample:** Tested against one Android device (`Infinix X6871`, MediaTek `0e8d:201d`); Samsung/Pixel/Xiaomi/OnePlus quirk testing remains for later verification milestones.

---

## 6. Recommended Next Implementation Step

Proceed to **M1-B: Swift / C-Interop MTP Transport Layer (`macOS/`)**:
- Define a Swift transport protocol in `macOS/` that abstracts device discovery, storage listing, directory browsing, file/folder read-write operations, and progress/cancellation so Phase 2 Wi-Fi transport can plug in cleanly.
- Implement the Phase 1 USB/MTP backend wrapping `libmtp` via a minimal C bridging module, enforcing single-session serialized access, uncached enumeration, clean memory/session teardown, and transient USB-reset retry handling.
