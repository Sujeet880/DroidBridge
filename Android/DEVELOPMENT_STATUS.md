# DroidBridge — Android Development Status

- **Current Milestone:** Production UI/UX, Performance & W2 Acceptance (`0.2.1`, `versionCode = 8`)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`
- **W2 Core Implementation Checkpoint:** `f9375a04a1119fe6ba7fc1c4c86c8bed77f6b665`

## Production UI/UX & Performance (`0.2.1`)

- **Performance Optimizations:** Cached `OkHttpClient` instances per `(host, spki, readTimeout, interfaceName)` in `DroidBridgeApiClient` to reuse TLS 1.3 sessions, `ConnectionPool`, and `Dispatcher` across 2-second `/v1/offers` polls and multi-file transfers; throttled transfer progress UI emissions to `>= 150 ms` intervals in `WifiTransferCoordinator` to avoid main-thread recomposition churn.
- **UI/UX Refinements:** Refined `HomeScreen` (`Send Files` primary CTA + compact `Switch Mac` / `Add Device` row + minimal `Available nearby` cards), `DevicesScreen` (removed visible `Check` button, moved `Enter Address` and `Remove Device` into three-dot menu with destructive confirmation dialog), `IncomingTransferOfferCard` (expandable multi-file details, `Change` destination, `Decline` / `Accept`), `TransferProgressCard` (`Sending to` / `Receiving from` labels), `HistoryScreen` (file-type icons, date grouping, `All`/`Sent`/`Received` filters, detail dialog with `Open File`), and `SettingsScreen` (added `Receiving Destination` picker).

## Automated & Physical Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`38` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37 `Medium_Phone_API_37.0`): **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - W1 pairing & automatic reconnection: **PASS**.
  - Mac-to-Android incoming offer & explicit acceptance: **PASS**.
  - Mac-to-Android real `2.1 MB` EMS file transfer: **PASS** (user-verified on `0.2.0`).
  - `0.2.1` (`versionCode = 8`) installed in place (`adb install -r` -> `Success`).

## Remaining Blockers

- Interactive physical Android-to-Mac sending, zero-byte/>4 GiB physical transfer, collision/insufficient-storage/cancel/interrupt hardware acceptance tests remain pending on-device execution.
- W3 (remote browsing) and Phase 4 (background receiving, Share Menu public intent-filter) remain gated on full W2 physical acceptance.
