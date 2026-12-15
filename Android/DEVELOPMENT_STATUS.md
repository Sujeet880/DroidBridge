# DroidBridge — Android Development Status

- **Current Milestone:** Phase 3 Security Hardening & Production Gate (`0.4.2`, `versionCode = 15` — **All Security Gates & Automated Fixtures Passing; Installed on Physical Phone**)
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

## Security & Engine Hardening (`0.4.2`)

- **Production Remote Mutation Gate (`RemoteFsSecurityGate.kt`):** Enforced `REMOTE_MUTATIONS_ENABLED = false` across both engine (`AndroidRemoteFsRelay`, `RemoteBrowseRepository`) and UI (`BrowseMacScreen`, `SettingsScreen`) until PR #2 merges to `main` and physical R4 macOS interoperability is verified.
- **Cursor Isolation, Revocation Cancellation, Concurrency & SAF Flags (`AndroidRemoteFsRelay.kt`, `AppContainer.kt`, `DroidBridgeViewModels.kt`):**
  - Bound pagination cursors to `(pairId, grantId, path, query)` via SHA-256 scope tag + 5-minute TTL (`410 EXPIRED` on mismatch/expiry).
  - Added active relay job cancellation (`cancelOperationsForGrant`, `cancelOperationsForPair`) on immediate grant/pairing revocation.
  - Enforced per-pair `Semaphore(2)` stream concurrency budget on relay downloads/uploads and checked `DocumentsContract.Document.FLAG_SUPPORTS_RENAME` / `FLAG_SUPPORTS_DELETE` SAF provider flags.
- **Shared Fixtures Verification (`Phase3RemoteFsTest.kt`):** Executed `Shared/REMOTE_V1_1_FIXTURES.json` vectors directly in automated unit tests alongside `RemoteFsSecurityGate` tests.

## Automated & Physical Verification (`0.4.2`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`46` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37 `Medium_Phone_API_37.0` / `emulator-5554`): **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - `0.4.2` (`versionCode = 15`) installed in place (`adb install -r` -> `Success`), preserving app data, paired MacBook, SAF permissions, and transfer history.
  - Cold-start (`am start -S -W`): `1517 ms` (initial post-install) / `1168 ms` (steady cold launch).
- **Exported APK:** `~/Desktop/DroidBridge-Phase3-Test-v0.4.2.apk` (`41M`, SHA-256 `c8dd7d0582c589de3b5f7ef1237f3a2d7bc7f2ef2c17d5ea575bd8a8a3956c8a`, `minSdkVersion = 26`, `targetSdkVersion = 36`, debug-signed).
- **User-Confirmed Physical Baseline (`0.3.0`–`0.3.2`):** W1 pairing/reconnect, bidirectional W2 transfers, macOS drag-and-drop, and Gallery Share Menu.

## Remaining Blockers

- **PR #2 Merge & macOS Phase 3 Counterpart (`577ce32` on `dev/macos`):** `PR #2` (`f8e846b`) remains `OPEN` awaiting merge to `main`, and macOS Phase 3 network routes await that merge; physical R4 (`Browse Mac`, `Mac -> Android` relay) and W4 two-MacBook runs remain pending macOS counterpart availability.
- **Phase 4 Background Receiving:** Deferred; no approved Phase 4 specification is published in `Docs/`.
