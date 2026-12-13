# DroidBridge macOS — M1-C: Native SwiftUI Application & Production UI/UX Foundation v1.0

- **Milestone:** M1-C — Native SwiftUI Application Foundation & Production UI/UX v1.0
- **Date:** 2026-12-13
- **Branch:** `dev/macos`
- **Status:** PARTIAL (Application built, ad-hoc signed, launched onscreen on `arm64`, Production UI/UX v1.0 applied, and 11/11 app unit tests + 9/9 core tests pass; interactive GUI upload/download, live USB plug/unplug inside the GUI, and Dark/Light user screenshots remain PENDING — superseded structurally by M2-A in [M2-A-Navigation-DragDrop-Validation.md](./M2-A-Navigation-DragDrop-Validation.md))

---

## 1. Application Architecture (`macOS/DroidBridgeApp/`)

`DroidBridgeApp` is a native SwiftUI / AppKit desktop application (`arm64`, `swift-tools-version: 6.0`) linking `DroidBridgeCore` (`DroidBridgeTransfer`) as a local Swift Package dependency without duplicating USB/MTP logic:

```text
macOS/DroidBridgeApp/
├── Package.swift
├── build_app.sh                                  # Builds arm64 binary & assembles signed DroidBridge.app
├── run_tests.sh                                  # Runs DroidBridgeApp Swift Testing unit suite
├── Sources/DroidBridgeApp/
│   ├── DesignSystem/DroidBridgeTheme.swift       # Centralized v1.0 dark/light tokens, spacing, radius, styles
│   ├── UserFacingErrorMapper.swift               # Friendly error mapping (no raw MTP/libusb diagnostics)
│   ├── LocalBrowserService.swift                 # Off-main-thread macOS folder enumeration
│   ├── USBDeviceMonitor.swift                    # Kernel-level IOKit IOUSBHostDevice attach/detach monitor
│   ├── AppViewModel.swift                        # Transport-neutral dual-pane, transfer & recovery state
│   ├── SettingsView.swift                        # Compact Appearance preference (Dark / System / Light)
│   ├── ContentView.swift                         # Finder-inspired dual-pane layout & transfer footer bar
│   └── DroidBridgeApp.swift                      # @main SwiftUI App + Settings scene
└── Tests/DroidBridgeAppTests/
    └── AppViewModelTests.swift                   # Isolated unit tests for browser, VM, theme, errors
```

### Bundle Identity & Build

- **Bundle Identifier:** `com.droidbridge.macos` (proposed stable identifier; pending Master Control formalization across release packaging)
- **Bundle Path (gitignored):** `macOS/DroidBridgeApp/build/DroidBridge.app`
- **Architecture:** `Mach-O 64-bit executable arm64`
- **Signing:** Ad-hoc (`Signature=adhoc`, no paid Apple Developer account required)
- **Full Xcode required:** **NO** (builds and launches directly via Command Line Tools `Swift 6.3.3` + `MacOSX.sdk`)

### Reproducible Build, Test & Launch Commands

```bash
# Run core USB/MTP unit tests (9/9):
./macOS/DroidBridgeCore/run_tests.sh

# Build and ad-hoc sign DroidBridge.app:
./macOS/DroidBridgeApp/build_app.sh

# Run DroidBridgeApp unit tests (6/6):
./macOS/DroidBridgeApp/run_tests.sh

# Launch the native macOS application:
open -n ./macOS/DroidBridgeApp/build/DroidBridge.app
```

---

## 2. Production UI/UX & Visual Design Specification v1.0 Adoption

1. **Centralized Design System:** [DroidBridgeTheme.swift](../DroidBridgeApp/Sources/DroidBridgeApp/DesignSystem/DroidBridgeTheme.swift)
2. **Dark Flagship Palette (exact verified HEX tokens):**
   - Background `#191B18`, Surface `#282B24`, Navigation Surface `#131512`, Elevated Surface `#30342B`, Primary Accent `#C2CB9C`, On Primary `#191B18`, Primary Text `#EEEBDD`, Secondary Text `#B0B2A6`, Tertiary Text `#858A7E`, Border/Divider `#393D34`, Selected Surface `#363D2E`, Disabled Surface `#292C26`, Disabled Text `#777B71`, Progress Track `#34392F`, Muted Gold `#C8A675`, Success `#8DBB87`, Warning `#D4B078`, Error `#D98680`.
3. **Light Palette & Live Switching:**
   - Approved Light tokens (`#F4F3EB`, `#E9EBE1`, `#E2E5DA`, `#505E38`, `#F7F7EF`, `#24271F`, `#606557`, `#CDD1C3`) plus WCAG-AA contrast-checked semantic counterparts.
   - `AppearancePreference` defaults to `.dark` (`UserDefaults` persisted) and switches live between **Dark (Default)**, **System**, and **Light** in `SettingsView` without restart.
4. **Contrast Verification:**
   - Dark `primaryText` (`12.02:1`), `secondaryText` (`6.68:1`), `onPrimary` on `primaryAccent` (`10.17:1`), `success` (`6.56:1`), `warning` (`7.04:1`), `error` (`5.25:1`).
   - Dark `tertiaryText` (`#858A7E`) measures `4.06:1` against `#282B24` (below 4.5:1 for small text), so all essential file metadata, paths, and status strings use `secondaryText` (`#B0B2A6`), reserving `tertiaryText` strictly for non-essential empty-state iconography.
   - Light `primaryText` (`12.59:1`), `secondaryText` (`4.99:1`), `onPrimary` on `primaryAccent` (`6.50:1`), `success`/`warning`/`error` (`5.44`/`4.82`/`5.17:1`).
5. **Information Minimalism:** [UserFacingErrorMapper.swift](../DroidBridgeApp/Sources/DroidBridgeApp/UserFacingErrorMapper.swift) translates all `TransferError` and filesystem errors into user-friendly actionable copy without exposing `PTP_ERROR_IO`, `LIBMTP_*`, hex object IDs, USB VID/PID, or protocol internals.
6. **Cancellation & Recovery States:** Distinctly surfaces `Transferring`, `Cancellation Requested`, `Cancelling…`, `Recovery Required`, `Cancelled`, `Completed` (dismissible), `Transfer Failed`, and `Disconnected`.

---

## 3. Verification Status

| Check | Status | Evidence |
| --- | --- | --- |
| `DroidBridgeCore` automated tests | PASS | `9/9` passed in `0.006 s` |
| `DroidBridgeApp` automated tests | PASS | `11/11` passed in `0.248 s` (includes 6 original M1-C tests + 5 M2-A navigation, selection, and drag-and-drop tests) |
| Native `arm64` `.app` build & ad-hoc sign | PASS | `com.droidbridge.macos`, `Mach-O 64-bit executable arm64` |
| Application launch & onscreen window | PASS | Rebuilt and relaunched (`1172×831` active onscreen window) |
| Interactive GUI Mac/Android browsing | PENDING | Requires manual user check (Terminal lacks macOS Accessibility/Screen Recording TCC permissions) |
| Interactive GUI upload / download / SHA-256 | PENDING | `macOS/DroidBridgeApp/build/gui_test/downloaded/` is currently empty; source `gui_upload_test.txt` (`SHA-256: b9a67477...3234e`) staged for user verification |
| Live GUI Dark & Light screenshots | PENDING | `screencapture` blocked by macOS Screen Recording TCC (`could not create image from display`); user screenshots requested |

---

## 4. Known Limitations & Recommended Next Step

1. **Automated UI screenshots blocked by TCC:** Headless terminal sessions cannot capture macOS displays (`screencapture`) or drive UI buttons (`osascript` Accessibility `-1728`) without granting macOS privacy permissions; user confirmation and screenshots are needed to sign off interactive M1-C GUI checks.
2. **USB Download Cancellation Timeout (`~60 s`):** Inherited from `libmtp` `ptp_usb_control_cancel_request` on MediaTek Android; UI immediately displays `Cancelling…` with an explanatory note while keeping the window responsive.
3. **Recommended Next Milestone:** Complete interactive GUI upload/download/Light+Dark screenshot sign-off for M1-C, then proceed to either Phase 1 desktop file-management polish (create folder, rename, delete with confirmation, multi-selection, drag-and-drop) or isolated **Wi-Fi W1** (Discovery & Secure Pairing per `Docs/PROTOCOL.md` v1.0).
