# DroidBridge — Android Development Status

- **Current Milestone:** W3 Startup Concurrency Hardening & Physical Verification (`0.3.2`, `versionCode = 12` — **Verified & Installed on Physical Phone**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`
- **W2 Refinement Checkpoint:** `7dc4118` (`0.2.2`, `versionCode = 9`)
- **W3 Share Menu Checkpoint:** `a8a23ab` (`0.3.0`, `versionCode = 10`)
- **W3 UX Refinement Checkpoint:** `070c564` (`0.3.1`, `versionCode = 11`)

## Startup Concurrency Hardening (`0.3.2`)

- **Async History Load & Clear Race (`LocalTransferRepository.kt`, `LocalTransferEngineTest.kt`):** Moved `sessionLock` and `historyClearedOrUpdated` before `init` (eliminating an initialization-order `NullPointerException` when `Dispatchers.IO` ran `init` before `sessionLock` was assigned) and guarded async `loadHistory()` against overwriting a `clearHistory()` or terminal persistence call that completed first. Added deterministic regression test `localTransferRepository_clearHistoryBeforeAsyncLoadDoesNotRestoreStaleRecords`.
- **Startup Staging Cleanup Ordering (`WifiTransferCoordinator.kt`):** Captured startup `cleanupAbandonedStagingFiles()` as `startupCleanupJob` and awaited `startupCleanupJob.join()` before creating/receiving staging files in `receivingStagingDir`.

## Automated & Physical Verification (`0.3.2`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`39` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37 `Medium_Phone_API_37.0` / `emulator-5554`): **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - `0.3.2` (`versionCode = 12`) installed in place (`adb install -r` -> `Success`), preserving app data, `Pritam's MacBook Air` pairing, and transfer history.
  - Comparable cold-start (`am start -S -W`): `1297 ms` (initial post-install) / `1070 ms` (steady cold launch), down from `1431 ms` (`0.3.0`) and `1119 ms` (`0.2.1`).
  - Physical screenshots (`Home`, `Devices`, `History`, `Settings`) inspected: clean layout, contrast, spacing, and preserved state.
- **Exported APK:** `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk` (`41M`, SHA-256 `1cd2a0867406c1e8dda7fe3badfc7c3db6ca146be9d777c3d9a4ee9872079bc4`, `minSdkVersion = 26`, `targetSdkVersion = 36`, debug-signed).
- **User-Confirmed Physical Baseline (`0.3.0`):** W1 pairing/reconnect, bidirectional W2 transfers (`2.1 MB` EMS Mac-to-Android, Android-to-Mac, macOS drag-and-drop), and Gallery Share Menu → Mac image transfer.

## Remaining Blockers

- **Interactive Physical W2/W3/W4 Hardware Cases:** Multi-file / Files-app sharing, interactive error-recovery/cancellation/collision runs, and simultaneous two-MacBook (`MacBook Air` + `MacBook Pro`) W4 testing require interactive multi-device execution against running macOS servers.
- **Phase 3 Remote Folder Browsing:** Remote folder access endpoints are not yet published/approved in `Docs/PROTOCOL.md`.
- **Phase 4 Background Receiving:** Deferred per roadmap.
