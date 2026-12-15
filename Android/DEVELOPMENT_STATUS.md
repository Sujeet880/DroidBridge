# DroidBridge — Android Development Status

- **Current Milestone:** W3 Production Android Share Menu Integration (`0.3.0`, `versionCode = 10` — **Implemented; Awaiting W3 Gallery/Files & W4 Multi-Mac Acceptance**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`
- **W2 Refinement Checkpoint:** `7dc4118` (`0.2.2`, `versionCode = 9`)

## W3 Share Menu Integration (`0.3.0`)

- **Manifest & Activity (`AndroidManifest.xml`, `MainActivity`):** Registered `ACTION_SEND` and `ACTION_SEND_MULTIPLE` (`*/*`) on `MainActivity` (`launchMode="singleTop"`), handling both cold launch (`onCreate`) and warm `onNewIntent` without re-importing on configuration change.
- **Share Intake & Recovery (`AppContainer`, `ShareIntentParser`, `DroidBridgeNavGraph`, `SendFilesViewModel`, `SendFilesScreen`):** Safely extracts `content://` URIs from `EXTRA_STREAM` and `ClipData`, takes persistable grants when offered, deduplicates URIs, navigates directly to `SendFilesScreen` with shared items preloaded, shows `Add Device` / `Change` recovery when no Mac is connected, and guards against duplicate submissions (`isSubmitting`).

## Automated & Physical Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`38` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37 `Medium_Phone_API_37.0`): **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - `0.3.0` (`versionCode = 10`) installed in place (`adb install -r` -> `Success`) and launched.
  - System Share Menu resolution (`ACTION_SEND` `image/jpeg`, `ACTION_SEND_MULTIPLE` `*/*`) verified for `com.droidbridge.android/.MainActivity`.
  - User-confirmed W1 pairing/reconnect and bidirectional W2 transfers (`2.1 MB` EMS Mac-to-Android, Android-to-Mac, macOS drag-and-drop) preserved.

## Remaining Blockers

- Interactive physical Share Menu transfers from Gallery/Files and W4 simultaneous two-MacBook physical testing (`MacBook Air` + `MacBook Pro` without internet) remain pending interactive hardware execution.
- Remote folder browsing (Phase 3) and background receiving (Phase 4) remain deferred.
