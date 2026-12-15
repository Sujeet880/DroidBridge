# DroidBridge — Android Development Status

- **Current Milestone:** Phase 3 Finalized Protocol v1.1 & Full Android Experience (`0.4.1`, `versionCode = 14` — **Milestones A, B & C Verified; Installed on Physical Phone**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`) + `Docs/PHASE_3_PROTOCOL.md` v1.1 (`f8e846b`, PR #2 into `main`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`
- **W2 Refinement Checkpoint:** `7dc4118` (`0.2.2`, `versionCode = 9`)
- **W3 Share Menu Checkpoint:** `a8a23ab` (`0.3.0`, `versionCode = 10`)
- **W3 UX Refinement Checkpoint:** `070c564` (`0.3.1`, `versionCode = 11`)
- **Startup Hardening Checkpoint:** `11e4710` (`0.3.2`, `versionCode = 12`)
- **Phase 3 R1–R3 Initial Checkpoint:** `4c6c255` (`0.4.0`, `versionCode = 13`)

## Phase 3 Finalized Engine & UI (`0.4.1`, Milestones A–C)

- **Shared Protocol v1.1 Finalized (`f8e846b`, PR #2):** Finalized `Docs/PHASE_3_PROTOCOL.md`, `Docs/PHASE_3_ROADMAP.md`, `Shared/REMOTE_V1_1_FIXTURES.json`, and `Docs/CHANGELOG.md` on `docs/phase3-protocol` and synchronized into `dev/android` (preserving `/v1/fs/mac/*` and `/v1/fs/android/*`).
- **Engine Completion (`RemoteFsApiClient.kt`, `RemoteBrowseRepository.kt`, `AndroidFolderGrantStore.kt`, `AndroidRemoteFsRelay.kt`):**
  - Added in-directory case-insensitive search (`query`), cursor expiry (`410 EXPIRED`) reset, `read_write` safe `rename` with `expectedModifiedAtEpochMs` stale check, and separate `allowDelete: false` (default) gated `delete` with strict non-empty directory rejection (`409 CONFLICT`, no recursive deletion).
  - Added relay `requestId` + `idempotencyKey` deduplication, ambiguous duplicate SAF child-name rejection (`409 CONFLICT`), and bounded file previews (`> 25 MiB` confirmation, `128 MiB` max staged preview with SHA-256 verification).
- **Production UI (`BrowseMacScreen.kt`, `BrowseMacViewModel.kt`, `SettingsScreen.kt`):** Added in-folder search bar, file/folder overflow menu (Preview, Download, Rename, confirmed Delete), in-app image/text preview dialog, and separate `Allow Delete` toggle for `read_write` grants in `SettingsScreen`.

## Automated & Physical Verification (`0.4.1`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`44` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37 `Medium_Phone_API_37.0` / `emulator-5554`): **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - `0.4.1` (`versionCode = 14`) installed in place (`adb install -r` -> `Success`), preserving app data, paired MacBook, and transfer history.
  - Cold-start (`am start -S -W`): `1874 ms` (initial post-install) / `1207 ms` (steady cold launch).
- **Exported APK:** `~/Desktop/DroidBridge-Phase3-Test-v0.4.1.apk` (`41M`, SHA-256 `31bc940fa8a99110cfc59e953c9ab731ffef0cbe351751df7e52d2e9e4c7717c`, `minSdkVersion = 26`, `targetSdkVersion = 36`, debug-signed).
- **User-Confirmed Physical Baseline (`0.3.0`–`0.3.2`):** W1 pairing/reconnect, bidirectional W2 transfers, macOS drag-and-drop, and Gallery Share Menu.

## Remaining Blockers

- **macOS Phase 3 Counterpart & Physical R4 / W4 Acceptance:** End-to-end physical Phase 3 interoperability (`Browse Mac` and `Mac -> Android` relay) requires macOS R1–R3 implementation against `Docs/PHASE_3_PROTOCOL.md` v1.1 (`f8e846b`), alongside interactive W4 two-MacBook testing.
- **Phase 4 Background Receiving:** Deferred; no approved Phase 4 specification is published in `Docs/`.
