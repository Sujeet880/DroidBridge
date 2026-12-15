# DroidBridge — Android Development Status

- **Current Milestone:** Phase 3 Final Closure & Phase 4 Readiness (`0.4.3`, `versionCode = 16` — **Shared Stream Budget, Snapshot Cursor, & Phase 4 Lifecycle Readiness Verified; Installed on Physical Phone**)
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

## Phase 3 Final Closure & Phase 4 Readiness (`0.4.3`)

- **Shared Stream Concurrency Budget (`SharedStreamBudget.kt`, `WifiTransferCoordinator.kt`, `AndroidRemoteFsRelay.kt`, `RemoteBrowseRepository.kt`, `AppContainer.kt`):** Enforced a single shared concurrency budget (`maxPerPair = 2`, `maxDeviceWide = 2`) across both W2 batch transfers and Phase 3 remote filesystem streams (`download`/`upload`), verified with `sharedStreamBudget_enforcesSharedLimitAcrossW2AndRemoteFs`.
- **Directory Snapshot Cursor Binding (`AndroidRemoteFsRelay.kt`):** Bound pagination cursors to `(pairId, grantId, path, query)` plus a SHA-256 directory snapshot digest (`size`, `name`, `sizeBytes`, `modifiedAtEpochMs`) so mid-pagination directory changes cleanly return `410 EXPIRED`.
- **Phase 4 Readiness (`ReceivingLifecycleReadiness.kt`):** Prepared Android-only notification channel (`droidbridge_transfers`), Android 13+ `POST_NOTIFICATIONS` check, battery-optimization exemption status, and API 29+ foreground-service data-sync capability check without registering an active service or inventing Phase 4 shared contracts.
- **Production Mutation Gate:** `RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED = false` remains enforced in both engine and UI until PR #2 merges to `main` and physical R4 macOS interoperability passes.

## Automated & Physical Verification (`0.4.3`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`47` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37 `Medium_Phone_API_37.0` / `emulator-5554`): **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - `0.4.3` (`versionCode = 16`) installed in place (`adb install -r` -> `Success`), preserving app data, paired MacBook, SAF permissions, and transfer history.
  - Cold-start (`am start -S -W`): `1741 ms` (initial post-install) / `1159 ms` (steady cold launch).
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.3.apk` (`41M`, SHA-256 `e3cccd283d6ebfba08487f23d3edd50bbaa9e0220598d30959091b4041ea5e2e`)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.2.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`
- **User-Confirmed Physical Baseline (`0.3.0`–`0.3.2`):** W1 pairing/reconnect, bidirectional W2 transfers, macOS drag-and-drop, and Gallery Share Menu.

## Remaining Blockers

- **PR #2 Merge & macOS Phase 3 Counterpart (`577ce32` on `dev/macos`):** `PR #2` (`f8e846b`) remains `OPEN` awaiting merge to `main`, and macOS Phase 3 network routes await that merge; physical R4 (`Browse Mac`, `Mac -> Android` relay) and W4 two-MacBook runs remain pending macOS counterpart availability.
- **Phase 4 Background Receiving:** Deferred; no approved Phase 4 specification is published in `Docs/`.
