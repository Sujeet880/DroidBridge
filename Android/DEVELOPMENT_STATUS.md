# DroidBridge — Android Development Status

- **Current Milestone:** Production File Manager & Phone Storage Access UX (`0.4.7`, `versionCode = 20` — **Implemented & 50/50 Unit + 18/18 API 26/29/37 Instrumentation Tests Passing; Physical `adb install -r` Pending Phone Reconnection**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`) + `Docs/PHASE_3_PROTOCOL.md` v1.1 (`f8e846b`, PR #2 `OPEN` into `main`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`
- **W2 Refinement Checkpoint:** `7dc4118` (`0.2.2`, `versionCode = 9`)
- **W3 Share Menu Checkpoint:** `a8a23ab` (`0.3.0`, `versionCode = 10`)
- **W3 UX Refinement Checkpoint:** `070c564` (`0.3.1`, `versionCode = 11`)
- **Startup Hardening Checkpoint:** `11e4710` (`0.3.2`, `versionCode = 12`)
- **Phase 3 R1–R3 Initial Checkpoint:** `4c6c255` (`0.4.0`, `versionCode = 13`)
- **Phase 3 Complete Experience Checkpoint:** `c5fef95` (`0.4.1`, `versionCode = 14`)
- **Phase 3 Security Hardening Checkpoint:** `b16d14f` (`0.4.2`, `versionCode = 15`)
- **Phase 3 Closure & Phase 4 Readiness Checkpoint:** `0864b63` (`0.4.3`, `versionCode = 16`)
- **API 26–29 TLS Fix Checkpoint:** `c15e43e` (`0.4.4`, `versionCode = 17`)
- **Scoped-IPv6 Pairing Fix Checkpoint:** `150f5bc` (`0.4.5`, `versionCode = 18`)
- **Global Incoming UX & Capability Fix Checkpoint:** `47bb3d9` (`0.4.6`, `versionCode = 19`)

## Production File Manager & Phone Storage Access (`0.4.7`)

- **Browse Mac File Manager (`BrowseMacScreen.kt`, `BrowseMacViewModel.kt`, `SettingsRepository.kt`):** Added connected Mac device switcher chips, persisted List/Grid view toggle (`browseViewMode`), persisted `Name`/`Size`/`Date` sorting (`browseSortBy`), multi-selection mode with bulk `Download` bar, 2-column grid tiles (`RemoteEntryGridTile`), and `mutedGold` folder icons while preserving `RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED = false` and existing preview/search/pagination/thumbnail flows.
- **Dedicated Phone Storage Access (`PhoneStorageAccessScreen.kt`, `DroidBridgeViewModels.kt`, `DroidBridgeNavGraph.kt`, `HomeScreen.kt`, `DevicesScreen.kt`, `SettingsScreen.kt`):** Replaced the inline Shared Folders subsection with a dedicated `Phone Storage Access` route reachable from `Home`, `Devices` overflow menu, and `Settings`. Supports per-Mac SAF folder management (`Add Folder`, `Guided Multi-Folder`, `Remove`, `Revoke All`), Android SAF restriction guidance, `read_only` default, and mutation-gated write/delete toggles.

## Automated & Device Verification (`0.4.7`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`50` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`18` instrumentation tests run, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`18` instrumentation tests run, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`18` instrumentation tests run, `0` failed, `0` skipped).
- **Emulator UI Verification (`emulator-5554`, `v0.4.7`):** Installed via `adb install -r` and verified `Home`, `Settings`, and `Phone Storage Access` layouts via screenshots.
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.7.apk` (`41M`, SHA-256 `a173278c756e516ede9f1f83e9863c3b8a8b390e390ac518d3cdf399128bb821`, `versionCode = 20`, `versionName = "0.4.7"`, `minSdk = 26`, `targetSdk = 36`, debug-signed)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.6.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Remaining Blockers

- **Physical Phone Disconnected (`1206931477134931`):** `Infinix X6871` disconnected from ADB before `v0.4.7` export; `adb install -r` of `v0.4.7` and physical verification of Browse Mac, Phone Storage Access, global incoming dialog, and notifications await phone reconnection.
- **PR #2 Merge & Phase 4:** `PR #2` (`f8e846b`) remains `OPEN` into `main`; Phase 4 specification is not yet published in `Docs/`.

## Global Incoming UX, Notifications, & Capability Fix (`0.4.6`)

- **Browse Mac Capability Fix (`WifiDeviceRepository.kt`, `RemoteBrowseRepository.kt`):** Verified `origin/dev/macos` (`0ffc6e0`) advertises `capabilities: ["transfer_v1", "remote_fs_v1"]` in `GET /v1/info`. Fixed `pairWithQrJson` to refresh `/v1/info` capabilities immediately on `PairingApiResult.Success`, and updated `RemoteBrowseRepository.listGrants()` to refresh `/v1/info` live when `peer.supportsRemoteFs` is false before reporting unsupported.
- **Global Incoming Transfer Dialog (`DroidBridgeNavGraph.kt`, `HomeScreen.kt`, `WifiTransferCoordinator.kt`):** Moved incoming offer approval out of `HomeScreen` into a root modal `Dialog` above `NavHost` so incoming offers appear on every screen (`Home`, `Devices`, `History`, `Settings`, `Browse Mac`, `Send Files`) with queue counter (`"Incoming offer 1 of N"`), destination picker, and error banner while preserving navigation and screen state.
- **Foreground Incoming & Transfer Notifications (`TransferNotificationManager.kt`, `TransferNotificationActionReceiver.kt`, `AndroidManifest.xml`, `MainActivity.kt`, `AppContainer.kt`):** Added `CHANNEL_OFFERS` (`IMPORTANCE_HIGH`, `VISIBILITY_PRIVATE`) with immutable `Accept`, `Decline`, and `View Files` actions synchronized with `WifiTransferCoordinator.pendingOffers`, plus receiving progress/completion notifications on `droidbridge_transfers` and Android 13+ `POST_NOTIFICATIONS` permission handling (no background polling or Phase 4 services).

## Automated & Device Verification (`0.4.6`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`48` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.6.apk` (`41M`, SHA-256 `bc38bde55b9235a513aac0ff259013e5de579393dfa3e021e1a93658951e4f32`, `versionCode = 19`, `versionName = "0.4.6"`, `minSdk = 26`, `targetSdk = 36`, debug-signed)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.5.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`
- **User-Confirmed Physical Baseline (`0.4.5` on `Infinix X6871`):** Mobile hotspot pairing/connectivity and Mac browsing of authorized Android files confirmed working.

## Remaining Blockers

- **Physical Phone Disconnected (`1206931477134931`):** `Infinix X6871` was not attached over ADB when `0.4.6` completed; `adb install -r` of `v0.4.6` and physical verification of global incoming dialog, notifications, and Browse Mac capability refresh await phone reconnection.
- **PR #2 Merge & Phase 4:** `PR #2` (`f8e846b`) remains `OPEN` into `main`; Phase 4 specification is not yet published in `Docs/`.
