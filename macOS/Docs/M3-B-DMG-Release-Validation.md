# DroidBridge macOS — M3-B: Standalone USB Application & DMG Release Validation

- **Milestone:** M3-B / Prompt 13B (Standalone USB Application & `1.0.2` Release Validation)
- **Branch:** `dev/macos`
- **Base Commit:** `4461a37` (Prompt 13B continuation on `M3-B`)
- **Application Version:** `1.0.2` (Build `3`, macOS USB Edition; `1.0.0` & `1.0.1` DMGs retained as fallbacks)
- **Bundle Identifier:** `com.droidbridge.macos`
- **Supported Platform:** Apple silicon (`arm64`), **macOS 26.0+** (`LSMinimumSystemVersion=26.0`, determined from `vtool -show-build` `minos 26.0` on bundled `libmtp 1.1.23` and `libusb 1.0.30`; executable compiled for `14.0`)
- **Physical Test Device:** Infinix GT 20 Pro (`Infinix X6871`, MTP mode, USB debugging disabled)
- **Personal USB Release Readiness:** **NOT READY** (`11/11` Core + `27/27` App automated tests, physical `100/100` MTP thumbnail check, physical `Keep Both` SHA-256 round-trips in both directions, `DroidBridge-1.0.2-arm64-USB.dmg` `hdiutil verify` + SHA-256, `/Applications/DroidBridge.app` user-authorized upgrade, `otool -L` / `LC_RPATH`, strict `codesign --verify`, and live `lsof -p 32239` runtime library loading all **PASS**; user interactive GUI verification of `1.0.2` thumbnails, Quick Look, refined `"File already exists"` dialog in `/Applications/DroidBridge.app` and separate clean-Mac verification remain **NOT TESTED**)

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

- **Filename:** `DroidBridge-1.0.2-arm64-USB.dmg` (previous `1.0.0` & `1.0.1` DMGs retained)
- **Local Path:** `/Users/dolly/Desktop/Work/DroidBridge/macOS/DroidBridgeApp/build/DroidBridge-1.0.2-arm64-USB.dmg`
- **Size:** `2,258,070` bytes (`2.2M`)
- **SHA-256:** `1117b9610a1f0f3aa7595f26b54c1e93ba5c5c2d2411106b4ea10dfd5310d0d1`
- **DMG Verification (`hdiutil verify`):** `VALID` (`CRC32 $7733BA38`)
- **DMG Contents:** `DroidBridge.app` (`1.0.2` Build `3`), `Applications -> /Applications`, `Licenses/`, `README_INSTALL.txt`
- **Previous Installers Retained:**
  - `/Users/dolly/Desktop/Work/DroidBridge/macOS/DroidBridgeApp/build/DroidBridge-1.0.1-arm64-USB.dmg` (`2,252,050` bytes, SHA-256 `23189c7ba829a248e2e62c779b2cd854b0ec8888d2bb400845242c6e1aa298c9`)
  - `/Users/dolly/Desktop/Work/DroidBridge/macOS/DroidBridgeApp/build/DroidBridge-1.0.0-arm64-USB.dmg` (`1,845,617` bytes, SHA-256 `96ece046363f19fe2d8777520fff3bee829816ee7d2e6892fc69cc4068bb1dc8`)

---

## 4. Prompt 13A / 13B Fixes, Refined Conflict Dialog & Physical Duplicate SHA-256 Results

- **Confirmed Thumbnail Root Cause & Fix (Preserved):** `UserDefaults` stored `droidbridge.gridTileSize = 100` (`thumbnailPixelDimension = 200`), whereas `AppViewModel.requestRemoteThumbnail(for:atVisibleIndex:)` omitted `pixelDimension` when calling `ThumbnailService.prefetchWindowRemote(...)`, saving thumbnails under `256` while `remoteThumbnailImage(for:)` queried `200` (`100%` cache miss). Passed `pixelDimension` uniformly, refreshed visible thumbnails on grid tile size changes, and added `NSImage(data:)` fallback.
- **Quick Look Focus & Presentation Fix (Preserved):** `OverlayNSView.mouseDown` and `handleLocalRowClick` resign active `NSText` search focus before Spacebar handling; `PreviewService` observes `NSWindow.willCloseNotification`, verifies `isReadableFile`, and reloads `QLPreviewPanel.shared()`.
- **Prompt 13B Refined File Conflict Dialog & Waiting State:**
  - Title set to `"File already exists"` (or `"Folder already exists"` for directories) with one concise sentence naming the destination folder, no redundant transfer direction or technical descriptions, and colliding filename displayed once.
  - Compact Existing vs Incoming size + friendly relative date (`Today, …` / `Yesterday, …`) comparison rows, plus `Save new copy as` showing the live generated `proposedKeepBothName` before clicking sage-green primary **Keep Both**.
  - `"Apply to all conflicts in this transfer"` checkbox appears only when additional batch items remain (`remainingQueuedCount > 0`).
  - While awaiting conflict choice, `AppTransferPhase.awaitingConflictResolution` and active banner / `TransfersPanelSheet` display `"Waiting for your choice"` without `"Transferring — Zero KB"` metrics until execution resumes.
- **Physical `Infinix GT 20 Pro` SHA-256 Duplicate Verification (`Keep Both`, isolated temp folder cleaned after check):**
  - `Mac -> Android`: uploaded two distinct `dup_note.txt` files (`Payload A` SHA-256 `fadad60c247957d3fd258eaea0d36c813fa3788a918268db397e441f9b4abae4`, `Payload B` `1f58fbe3cd284c7390f75be64a64122eaf8aebb1fd298f0e02303f34179593a5`); direct overwrite blocked by `.fail`; resolved `Keep Both` -> `dup_note (1).txt`; re-downloaded both and verified exact SHA-256 match.
  - `Android -> Mac`: pre-existing `dup_note.txt` (`bccc2e063933a989a233ec5d212e250ae66e20e9dcd7d823e819c3cbf79b6cc8`) preserved untouched; downloaded remote copy saved as `dup_note (1).txt` (`1f58fbe3cd284c7390f75be64a64122eaf8aebb1fd298f0e02303f34179593a5`).
- **Physical MTP Thumbnails (`mtp-probe-cli test-thumbnails`):** `100/100` hits in `0.672 s`.

---

## 5. Automated & Installed-App Verification (`1.0.2` Build `3`)

| Check | Outcome | Evidence |
|---|---|---|
| `DroidBridgeCore` regression suite (`./macOS/DroidBridgeCore/run_tests.sh`) | **PASS** | `11/11` tests in `1` suite (`0.006 s`) |
| `DroidBridgeApp` regression suite (`./macOS/DroidBridgeApp/run_tests.sh`) | **PASS** | `27/27` tests in `2` suites (`1.034 s`) |
| Mount `1.0.2` DMG & upgrade `/Applications/DroidBridge.app` (user authorized) | **PASS** | Upgraded via `ditto`; `1.0.0` & `1.0.1` DMGs retained |
| Installed bundle metadata, signature & dependencies | **PASS** | `1.0.2` (`3`), `com.droidbridge.macos`, `LSMinimumSystemVersion=26.0`, strict `codesign --verify` valid, `otool -L` clean |
| Installed native launch & portable runtime library loading (`lsof -p 32239`) | **PASS** | `/Applications/DroidBridge.app/Contents/MacOS/DroidBridge` (`PID 32239`) loaded `/Applications/DroidBridge.app/Contents/Frameworks/libusb-1.0.0.dylib`, `libmtp.9.dylib`, `AppIcon.icns` (zero Homebrew runtime loads) |
| Interactive GUI verification in installed `/Applications/DroidBridge.app` (`1.0.2`: refined conflict dialog, `"Waiting for your choice"`, thumbnails, Quick Look) | **NOT TESTED** | Launched `PID 32239` for user verification; awaiting interactive spot-check |
| Clean-Mac (no Homebrew / no CLT) verification | **NOT TESTED** | Verified via `otool -L` / `otool -l` / `lsof -p` on dev Mac; separate clean-Mac host test not executed |

---

## 6. Remaining Limitations & Cost

- **Known Functional Limitations Preserved:** `~60 s` MediaTek/libmtp native download cancellation timeout (responsive UI + recovery); external Finder recursive-folder promises remain unsupported (single/multi-file external Finder promises and internal folder drops supported).
- **Distribution Limitations:** Personal-use ad-hoc signed build (Gatekeeper requires right-click Open / Privacy & Security approval); LGPL-2.1 source-offer compliance required before public distribution; requires macOS `26.0+` on `arm64` due to Homebrew library deployment targets.
- **Additional Mandatory Cost:** `$0` (no paid Apple Developer membership or third-party tooling required).
