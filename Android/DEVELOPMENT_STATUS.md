# DroidBridge — Android Development Status

- **Current Milestone:** W2 Refinement & UX Polish (`0.2.2`, `versionCode = 9` — **Complete; Advancing to W3**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`
- **W2 Core Implementation Checkpoint:** `f9375a04a1119fe6ba7fc1c4c86c8bed77f6b665`

## W2 Refinement & Reliability (`0.2.2`)

- **UX Refinements:** One-tap `Send Files` auto-launches the native file picker when connected; `TransferProgressCard` adds `Verifying…`, `Send More` / `Done` on completion, and `Retry` / `Dismiss` on failure; `SettingsRepository` persists `selectedMacId` across restarts.
- **Connection & Cache Reliability:** `DroidBridgeApiClient` evicts stale `ConnectionPool` entries on `IOException`; `WifiDeviceRepository` deduplicates concurrent `verifyTrustedDevice` calls; `WifiTransferCoordinator` triggers debounced re-verification when `GET /v1/offers` hits `NetworkError`.

## Automated & Physical Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`38/38` unit tests, `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37): **PASSED** (`17/17` instrumentation tests).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** User-confirmed bidirectional W2 transfers (Mac-to-Android `2.1 MB` EMS, Android-to-Mac, macOS drag-and-drop), W1 pairing & automatic reconnect, and `0.2.2` (`versionCode = 9`) installed in place (`adb install -r` -> `Success`).
