# DroidBridge macOS — M3-B: Standalone USB Application & DMG Release Validation

- **Milestone:** M3-B (Standalone USB Application & DMG Release)
- **Branch:** `dev/macos`
- **Base Commit:** `430bae5`
- **Proposed Application Version:** `1.0.0` (Build `1`, macOS USB Edition)
- **Bundle Identifier:** `com.droidbridge.macos`
- **Supported Platform:** Apple silicon (`arm64`), **macOS 26.0+** (`LSMinimumSystemVersion=26.0`, determined from `vtool -show-build` `minos 26.0` on bundled `libmtp 1.1.23` and `libusb 1.0.30`; executable compiled for `14.0`)
- **Physical Test Device:** Infinix GT 20 Pro (`Infinix X6871`, MTP mode, USB debugging disabled)
- **Personal USB Release Readiness:** **NOT READY** (All `12/12` dev-build manual GUI checks, `10/10` Core + `24/24` App tests, physical `mtp-probe-cli validate-all` SHA-256 verification, DMG `hdiutil verify` + SHA-256, `/Applications/DroidBridge.app` install, `otool -L` / `LC_RPATH`, strict `codesign --verify`, and live `lsof` runtime library loading passed; interactive GUI spot-check of the installed `/Applications/DroidBridge.app` binary and separate clean-Mac verification remain **NOT TESTED**)

---

## 1. Closed M3-A USB Acceptance & Physical SHA-256 Verification

- **Manual GUI Acceptance (`12/12` PASS reported by user on `430bae5`):**
  1. Mac & Android navigation (Back, Forward, Up, Home, breadcrumbs) — **PASS**
  2. Grid View & actual thumbnails — **PASS**
  3. Spacebar Quick Look — **PASS**
  4. Multi-selection — **PASS**
  5. Mac-to-Android drag and drop — **PASS**
  6. Copy / Paste — **PASS**
  7. Create folder, rename & confirmed deletion — **PASS**
  8. USB disconnect / reconnect — **PASS**
  9. Dark & Light appearance — **PASS**
  10. Android-to-Mac internal drag and drop (single file, multi-file, folder, folder target) — **PASS**
  11. Android-to-external-Finder / Desktop single & multiple file drag — **PASS**
  12. Transfer queue, progress & history — **PASS**
- **Isolated Physical SHA-256 Verification (`./macOS/DroidBridgeCore/.build/debug/mtp-probe-cli validate-all`):** **PASS**
  - Small file (`64 B`) round-trip SHA-256: `ea215f091760bb9a06e5e0586080b18652f62edbd3ebe4e24636c9ffe6a03d2b` (match)
  - `0 B` empty file, `binary_sample.bin`, `file with spaces 01.txt`, Unicode `नमस्ते_DroidBridge_🚀.txt`: all SHA-256 matched
  - `100 MiB` upload (`3.58 s`, `27.92 MiB/s`, `6405` progress events) & download (`3.54 s`, `28.26 MiB/s`, `6404` progress events): SHA-256 matched (`3a489d6cc77eba655ca477310189df21bfd2f66de57a5d13888973c02b999272`)
  - Recursive nested folder (`3` folders, `3` files): SHA-256 matched; upload/download cancel recovery + isolated folder cleanup verified (`closed`)

---

## 2. Standalone Release Build, Dependencies, Signing & Licensing

- **Reproducible Scripts:**
  - [`macOS/DroidBridgeApp/build_app.sh`](../DroidBridgeApp/build_app.sh) (`--release`)
  - [`macOS/DroidBridgeApp/package_dmg.sh`](../DroidBridgeApp/package_dmg.sh)
- **Bundled Non-System Runtime Libraries (`Contents/Frameworks/`):**
  - `libmtp 1.1.23` -> `@rpath/libmtp.9.dylib` (`minos 26.0`, `sdk 26.2`, `LGPL-2.1-or-later`)
  - `libusb 1.0.30` -> `@loader_path/libusb-1.0.0.dylib` from `libmtp.9.dylib` / `@rpath/libusb-1.0.0.dylib` (`minos 26.0`, `sdk 26.4`, `LGPL-2.1-or-later`)
- **Portability Verification (`otool -L` / `otool -l` on installed `/Applications/DroidBridge.app`):**
  - Executable links ONLY `@rpath/libmtp.9.dylib`, `/System/Library/Frameworks/...`, `/usr/lib/libSystem.B.dylib`, `/usr/lib/libobjc.A.dylib`, and system `/usr/lib/swift/...`.
  - `LC_RPATH`: `/usr/lib/swift`, `@loader_path`, `@executable_path/../Frameworks` (zero `/opt/homebrew`, `/usr/local`, `/Library/Developer`, or `/Users/` paths).
- **Signing & Licensing:**
  - Signed bottom-up (`libusb-1.0.0.dylib` -> `libmtp.9.dylib` -> `DroidBridge.app`) using free ad-hoc signing (`codesign --force --sign -`).
  - `codesign --verify --deep --strict --verbose=2 /Applications/DroidBridge.app`: `valid on disk`, `satisfies its Designated Requirement`.
  - `spctl --assess --type execute --verbose=4 /Applications/DroidBridge.app`: `rejected` (expected for personal-use ad-hoc signing; **NOT Developer ID signed or notarized**).
  - Third-party LGPL-2.1 notices (`libmtp-COPYING.txt`, `libusb-COPYING.txt`, `THIRD_PARTY_NOTICES.txt`) bundled in both `DroidBridge.app/Contents/Resources/Licenses/` and DMG `Licenses/`, documenting source availability and library replacement obligations prior to any public redistribution.

---

## 3. DMG Artifact Details (Excluded from Git)

- **Filename:** `DroidBridge-1.0.0-arm64-USB.dmg`
- **Local Path:** `/Users/dolly/Desktop/Work/DroidBridge/macOS/DroidBridgeApp/build/DroidBridge-1.0.0-arm64-USB.dmg`
- **Size:** `1,845,617` bytes (`1.8M`)
- **SHA-256:** `96ece046363f19fe2d8777520fff3bee829816ee7d2e6892fc69cc4068bb1dc8`
- **DMG Verification (`hdiutil verify`):** `VALID` (`CRC32 $473A9C5F`)
- **DMG Contents:** `DroidBridge.app`, `Applications -> /Applications`, `Licenses/`, `README_INSTALL.txt`

---

## 4. Automated & Installed-App Verification

| Check | Outcome | Evidence |
|---|---|---|
| `DroidBridgeCore` regression suite (`./macOS/DroidBridgeCore/run_tests.sh`) | **PASS** | `10/10` tests in `1` suite (`0.007 s`) |
| `DroidBridgeApp` regression suite (`./macOS/DroidBridgeApp/run_tests.sh`) | **PASS** | `24/24` tests in `2` suites (`1.258 s`) |
| Mount DMG & install into `/Applications/DroidBridge.app` | **PASS** | Installed via `ditto`, `Applications` pre-check clean |
| Installed bundle metadata & icon | **PASS** | `1.0.0` (`1`), `com.droidbridge.macos`, `LSMinimumSystemVersion=26.0`, `32` icon reps |
| Installed native launch & portable runtime library loading (`lsof -p 24691`) | **PASS** | `/Applications/DroidBridge.app/Contents/MacOS/DroidBridge` (`PID 24691`) loaded `/Applications/DroidBridge.app/Contents/Frameworks/libusb-1.0.0.dylib`, `libmtp.9.dylib`, `AppIcon.icns` (zero Homebrew runtime loads) |
| Interactive GUI spot-check in installed `/Applications/DroidBridge.app` | **NOT TESTED** | Terminal lacks TCC Screen Recording / Accessibility permissions; awaiting user spot-check in running `/Applications/DroidBridge.app` (`PID 24691`) |
| Clean-Mac (no Homebrew / no CLT) verification | **NOT TESTED** | Verified via `otool -L` / `otool -l` / `lsof -p` on dev Mac; separate clean-Mac host test not executed |

---

## 5. Remaining Limitations & Cost

- **Known Functional Limitations Preserved:** `~60 s` MediaTek/libmtp native download cancellation timeout (responsive UI + recovery); external Finder recursive-folder promises remain unsupported (single/multi-file external Finder promises and internal folder drops supported).
- **Distribution Limitations:** Personal-use ad-hoc signed build (Gatekeeper requires right-click Open / Privacy & Security approval); LGPL-2.1 source-offer compliance required before public distribution; requires macOS `26.0+` on `arm64` due to Homebrew library deployment targets.
- **Additional Mandatory Cost:** `$0` (no paid Apple Developer membership or third-party tooling required).
