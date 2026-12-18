# DroidBridge — Android Development Status

- **Current Milestone:** **Evidence-Led Bug-Fix Batch 02 (`0.5.6`, `versionCode = 35`)** — Fixed Master Control supervisor/service/concurrency findings (`ConnectionSupervisor` confirmed-service-running reconciliation, `onServiceForegroundPromoted()` promotion gate, legitimate foreground recovery of previously enabled Background Availability, per-pair serialized heartbeat `Mutex`, independent per-peer loops without `awaitAll` barriers, `stopPolling()` cancellation of immediate poll jobs, and removal of continuous `WAKE_LOCK`/`WifiLock` retention); **69/69 Unit Tests (`sideload` & `standard`) + 0 Lint Errors + 26/26 Physical `Infinix_X6871` (Android 16) Instrumentation Tests Passing; Installed In-Place on `Infinix_X6871`; Synchronized with macOS `09e0280` (`1.4.0-phase4-qa`, build `32`)**
- **Protocol Version & Baseline:** `origin/main` `5cd97ed1dd3156e0c9ba439e2744323eb6a3c33b` (`Docs/PROTOCOL.md` v1.0, `Docs/PHASE_3_PROTOCOL.md` v1.1 [PR #2 merged], `Docs/TEXT_BRIDGE_PROTOCOL.md` v1.0 [PR #3 merged], `Docs/PHASE_4_PROTOCOL.md` v1.0 + `Docs/PHASE_4_ROADMAP.md` + `Docs/UI_UX_DESIGN_SYSTEM.md` + `Docs/STORAGE_AUTHORIZATION.md` + `Shared/BACKGROUND_V1_FIXTURES.json` [PR #4 merged])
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
- **Production File Manager & Phone Storage Access Checkpoint:** `0413340` (`0.4.7`, `versionCode = 20`)
- **Text Bridge Checkpoint:** `2aedc4b` (`0.4.8`, `versionCode = 21`)
- **Core Transfer Fix & Text Notifications Checkpoint:** `73f63a2` (`0.4.9`, `versionCode = 22`)
- **Phone Storage UI Filter Checkpoint:** `a0fdc0d` (`0.4.10`, `versionCode = 23`)
- **Share Menu & `encodeDefaults` Grant Sync Checkpoint:** `4dfcb45` (`0.4.11`, `versionCode = 24`)
- **High-Fidelity UX & Grant Sync Mutex Checkpoint:** `6e8cc88` (`0.4.12`, `versionCode = 25`)
- **Concept 02 Liquid Glass Initial Checkpoint:** `2d4b85f` (`0.4.13`, `versionCode = 26`)
- **Liquid Glass Production UI Refinement Checkpoint:** `36a8c3c` (`0.4.14`, `versionCode = 27`)
- **Final History Refinement Checkpoint:** `e07f2ec` (`0.4.15`, `versionCode = 28`)
- **Synchronized `origin/main` Merge:** `8dd19f7` (merging `5cd97ed`)
- **Phase 4 Initial Implementation Checkpoint:** `6f27139` (`0.5.0`, `versionCode = 29`)
- **Connectivity Recovery Prep Checkpoint:** `bcef0d5` (`0.5.1`, `versionCode = 30`)
- **Connectivity Loop Fix & Physical Recovery Checkpoint:** `c9fc325` + `0298da7` (`0.5.2`, `versionCode = 31`)
- **Background Text Notification Fix Checkpoint:** `16498a9` (`0.5.3`, `versionCode = 32`)

## Evidence-Led Bug-Fix Batch 02 (`0.5.6`)

- **Confirmed Lifecycle & Concurrency Fixes (`ConnectionSupervisor.kt`, `DroidBridgeConnectionService.kt`, `WifiTransferCoordinator.kt`, `AndroidManifest.xml`):**
  - **Confirmed Service-Running Reconciliation:** `ConnectionSupervisor.computeShouldRunConnectivity(...)` now requires `serviceRunning` (`foreground || (backgroundEnabled && serviceRunning && networkAvailable)`). `_isBackgroundServiceRunning` is set **only** after `startForeground(...)` succeeds (`onServiceForegroundPromoted()`), never before promotion.
  - **Legitimate Foreground Recovery & Permission/Stop Respect:** `onForegroundChanged(true)` recovers `DroidBridgeConnectionService` if `backgroundAvailabilityEnabled == true` and `hasNotificationPermission == true` (e.g., after an in-place app update), while respecting explicit `Stop`, permission denial, and force-stop.
  - **Per-Pair Heartbeat Serialization & Independent Peer Loops:** Added per-`pairId` `Mutex` (`pairHeartbeatLocks`) in `sendSingleHeartbeat(...)` to prevent overlapping scheduled/immediate heartbeats, replaced `awaitAll` barriers with independent per-peer `peerHeartbeatJobs` and `perPeerTextJobs`, and tracked `immediatePollJobs` so `stopPolling()` cancels all in-flight immediate polls.
  - **Removed Continuous Lock Retention:** Removed continuous `PARTIAL_WAKE_LOCK` / `WifiLock` retention from `DroidBridgeConnectionService` and `WAKE_LOCK` from `AndroidManifest.xml`.
- **Trusted-Pair Recovery Diagnosis (`DB-QA-009` Provisional):**
  - Physical `Infinix_X6871` diagnostics showed `files/droidbridge_trusted_peers.enc` (402 bytes) had been reset during `connectedSideloadDebugAndroidTest` execution on the physical phone (`10:05`), while `selected_mac_id` remained in `droidbridge_settings.xml`. `TrustedPeerStore` (`AndroidKeyStore` AES-256-GCM) itself preserves pairings across `adb install -r` with the same signing key (`2640ee07`).
- **Automated & Physical Verification (`0.5.6`):**
  - `./gradlew assembleSideloadDebug assembleStandardDebug testSideloadDebugUnitTest testStandardDebugUnitTest lintSideloadDebug lintStandardDebug`: **PASSED** (`69` unit tests on both `sideload` & `standard`, `0` failed, `0` skipped; `0` lint errors on both flavors).
  - `./gradlew connectedSideloadDebugAndroidTest` on physical `Infinix_X6871` (`1206931477134931`, Android 16): **PASSED** (`26` tests, `0` failed, `0` skipped).
  - Installed `~/Desktop/DroidBridge-Phase4-Test-v0.5.6-sideload.apk` (`versionCode = 35`, SHA-256 `5b2ae22e8ca712b41bfa7fd6a68761ffee1a8ff8deb2ec27bb241cde2712c250`, `apksigner verify` v2 valid) via `adb install -r`, granted `POST_NOTIFICATIONS`, and verified cold launch (`TotalTime: 1505 ms`).
  - Standard SAF APK: `Android/app/build/outputs/apk/standard/debug/app-standard-debug.apk` (SHA-256 `a2bcf4d6011030b4183e4c8fc4a7756f538a15d58bd97b49c4f5fdf7360efded`).
  - **Two-Minute Physical Smoke Gate & Full Soak:** Pending interactive QR re-pairing on `Infinix_X6871` with MacBook Air/Pro.

## Consolidated QA Bug-Fix Batch 01 (`0.5.5`)

- **Defects Resolved:**
  - **`DB-QA-004` & `DB-QA-008` (`ConnectionSupervisor.kt`, `WifiTransferCoordinator.kt`, `DroidBridgeConnectionService.kt`, `AndroidManifest.xml`):**
    - Parallelized per-peer loops in `ConnectionSupervisor.ensureHeartbeatLoop()` / `triggerImmediateHeartbeatForNewPeers()` and `WifiTransferCoordinator` (`textPollingJob`, `pollNow`), preventing one unreachable/slow Mac from delaying heartbeats or Text Bridge inbox polling for another connected Mac.
    - Added throttled (`>= 5s` per peer) `verifyTrustedDevice(macId)` recovery in `ConnectionSupervisor.sendSingleHeartbeat` on network/HTTP errors (sleep/wake, IP/port change).
    - Added `WAKE_LOCK` + `WifiManager.WifiLock` (`WIFI_MODE_FULL_LOW_LATENCY` / `WIFI_MODE_FULL_HIGH_PERF`) and `PARTIAL_WAKE_LOCK` inside `DroidBridgeConnectionService` (`connectedDevice` FGS), released cleanly on `ACTION_STOP` / `onDestroy()`.
  - **`DB-QA-005` (`DroidBridgeNavGraph.kt`, `TextBridgeTest.kt`):** Added `DeviceSelectionNavigationPolicy` + `returnHomeAfterDeviceSelect` so explicit device selection initiated from `Home` automatically returns to `Home` with the newly selected Mac, while preserving the standalone `Devices` tab workflow.
  - **`DB-QA-007` (`TextBridgeViewModel.kt`, `TextBridgeRepository.kt`, `AppContainer.kt`, `TransferNotificationManager.kt`):** Filtered `TextBridgeUiState.sentMessages` and `receivedMessages` strictly by `selectedPairId`, changed the 20-message RAM cap in `TextBridgeRepository` to per-`pairId` so switching Macs preserves independent histories, and updated `TransferNotificationManager.syncReceivedTexts(messages, visiblePairId)` so foreground suppression applies only to the currently visible `pairId`.
- **Automated & Physical Verification (`0.5.5`):**
  - `./gradlew assembleSideloadDebug assembleStandardDebug testSideloadDebugUnitTest testStandardDebugUnitTest lintSideloadDebug lintStandardDebug`: **PASSED** (`68` unit tests on both `sideload` & `standard`, `0` failed, `0` skipped; `0` lint errors on both flavors).
  - `./gradlew connectedSideloadDebugAndroidTest` on physical `Infinix_X6871` (`1206931477134931`, Android 16): **PASSED** (`26` tests, `0` failed, `0` skipped).
  - Installed `~/Desktop/DroidBridge-Phase4-Test-v0.5.5-sideload.apk` (`versionCode = 34`, SHA-256 `46ce1d64f7c7639d8dee72e1cc31bf632b3dcb4b73ccd06fb5b05d9d315aae85`, `apksigner verify` v2 valid) on `Infinix_X6871` (`1206931477134931`), verified cold launch (`TotalTime: 1326 ms`) and live LAN mDNS discovery of both `Sujit's MacBook Pro` and `Pritam's MacBook Air`.
  - Standard SAF APK: `Android/app/build/outputs/apk/standard/debug/app-standard-debug.apk` (SHA-256 `b5e886b66335ea9e1daa8a5bb2cf01ae795caf3d757b1295dbd2921a5842bd7f`).
  - Live dual-Mac pairing, 5/15/30m soak, and 20/20/20 Text Bridge latency benchmarks remain **Pending Live Mac Retest**.

## Consolidated Feature Completion Checkpoint (`0.5.4`)

- **Remaining Implementation Gaps Resolved:**
  - **Remote Revocation Cleanup (`WifiDeviceRepository.kt`, `WifiTransferCoordinator.kt`, `AppContainer.kt`):** `markPeerUnauthorized(macId, message)` now invokes `onPairRevoked(record.pairId)` so remote `401`/`403` revocation immediately clears folder grants, cancels active `AndroidRemoteFsRelay` operations, clears Text Bridge messages/notifications, and clears pending incoming file offers/notifications via `WifiTransferCoordinator.clearOffersForPair(pairId)`.
  - **Heartbeat-Triggered Immediate Poll Dispatch (`ConnectionSupervisor.kt`, `WifiTransferCoordinator.kt`):** `sendSingleHeartbeat` now triggers `wifiTransferCoordinator.pollNow(offers, text)` whenever an accepted `background_v1` heartbeat reports `pendingFileOffers > 0` or `pendingTextMessages > 0`, eliminating up-to-5s background polling wait on pending deliveries.
  - **Regression Test (`Phase4BackgroundAndStorageTest.kt`):** Added `backgroundHeartbeatResponse_parsesPendingOffersAndTextsForImmediateDispatch`.
- **Automated Verification (`0.5.4`):**
  - `./gradlew assembleSideloadDebug assembleStandardDebug testSideloadDebugUnitTest testStandardDebugUnitTest lintSideloadDebug lintStandardDebug`: **PASSED** (`67` unit tests on both `sideload` & `standard`, `0` failed, `0` skipped; `0` lint errors on both flavors).
  - `./gradlew connectedSideloadDebugAndroidTest` (final-revision `b28691a` / `v0.5.4`):
    - **API 26 (`DroidBridge_API26`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
    - **API 29 (`DroidBridge_API29`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
    - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
- **Feature Freeze & Multi-Device QA Preparation:**
  - Approved feature scope and Concept 02 Liquid Glass UI frozen at `b28691a` (`0.5.4`, `versionCode = 33`), synchronized with macOS `334b8bc` (`1.4.0-phase4-test`, build `30`) and `origin/main` `5cd97ed`.
  - Install in place across test devices with `adb install -r ~/Desktop/DroidBridge-Phase4-Test-v0.5.4-sideload.apk` (preserves existing trusted pairings, folder grants, settings, and history). Physical `Infinix_X6871` (`1206931477134931`) was not attached during freeze prep; in-place physical install/smoke check remains pending attachment.
  - **Isolated Mutation Test Data Rule:** Create dedicated disposable test folders (`DroidBridge_QA_Sandbox/`) with synthetic test files for R4 upload/mkdir/rename/delete verification; never run destructive mutation tests against personal folders.
- **Security Gate Status:** `RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED = false` remains enforced until consolidated cross-platform security and R4 acceptance pass.
- **Exported & Retained Desktop APKs:**
  - Latest (`sideload`): `~/Desktop/DroidBridge-Phase4-Test-v0.5.4-sideload.apk` (`versionCode = 33`, `versionName = "0.5.4"`, SHA-256 `d3c60489e8b32c16d3304f6d7da53163a89adb3613f5d0f2df25682f7a9b0f36`, `apksigner verify` v2 valid)
  - Standard SAF APK: `Android/app/build/outputs/apk/standard/debug/app-standard-debug.apk` (SHA-256 `93a59283b55ee292d956d3354cd1f5a905fc1b2fb216a7a42f79daae85d9d198`)
  - Previous Desktop: `~/Desktop/DroidBridge-Phase4-Test-v0.5.3-sideload.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`
- **Consolidated Cross-Platform QA Checklist (Pending Interactive Dual-Device Execution):**
  - **Background & Connectivity (B4):** 5/15/30-min background & screen-lock soak, Mac server restart/sleep-wake recovery, hotspot/router Wi-Fi switching, explicit Stop (`unavailable` heartbeat), 60-min idle battery measurement, and two-Mac isolation.
  - **Notifications & Text Bridge:** 20 foreground + 20 active-other-app + 20 screen-lock Text Bridge deliveries (100% delivery, zero duplicates, p95 <= 5s, max <= 10s), `Copy Text` / `Open` actions, and notification permission denial/recovery.
  - **Background File Receiving & W2/W3 Edge Cases:** >= 10 background file offers, notification `Review` / `Accept` / `Decline`, screen-off file transfer with SHA-256 verification, multi-file & document Share Menu, cancellation, collision, and insufficient-storage recovery.
  - **Phase 3 Remote Filesystem (R4):** Cross-platform browsing, search, pagination, thumbnails, >25 MiB preview confirmation, `shared_storage` vs `selected_folder` isolation, and (once enabled for QA) `upload`, `mkdir`, `rename`, confirmed `delete`, and immediate `401`/`403` revocation cleanup.
  - **Performance:** Cold-start timing comparison and large-file (`> 4 GiB`) streaming throughput.

## Background Text Bridge Notification Fix & Consolidated Verification (`0.5.3`)

- **Confirmed Defect & Fix (`AppContainer.kt`, `Phase4BackgroundAndStorageTest.kt`):**
  - Previously, `AppContainer` combined `textBridgeRepository.receivedMessages` only with `_isTextBridgeVisible`. When a user stayed on `TextBridgeScreen` and switched to another app or locked the screen (`DisposableEffect` remained active in the NavBackStack), `isTextBridgeVisible` stayed `true`, suppressing incoming Text Bridge notifications in `TransferNotificationManager.syncReceivedTexts(...)` even while DroidBridge was backgrounded.
  - **Fix:** Combined `textBridgeRepository.receivedMessages`, `_isTextBridgeVisible`, and `connectionSupervisor.isForegroundActive` (`effectivelyVisible = visible && foreground`), so notifications are suppressed **only** when Text Bridge is actively visible in the foreground.
- **Physical & Automated Verification (`0.5.3`):**
  - `./gradlew assembleSideloadDebug assembleStandardDebug testSideloadDebugUnitTest testStandardDebugUnitTest lintSideloadDebug lintStandardDebug`: **PASSED** (`66` unit tests on both `sideload` & `standard`, `0` failed, `0` skipped; `0` lint errors on both flavors).
  - `./gradlew connectedSideloadDebugAndroidTest`:
    - **API 26 (`DroidBridge_API26`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
    - **API 29 (`DroidBridge_API29`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
    - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
  - **Physical Phone (`Infinix_X6871`, `1206931477134931`):** Installed `v0.5.3-sideload` (`versionCode = 32`) in place via `adb install -r` preserving all app data; verified live `Connected` to `Pritam's MacBook Air`, `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_CONNECTED_DEVICE`, `MANAGE_EXTERNAL_STORAGE`, and all 4 registered notification channels (`droidbridge_incoming_offers`, `droidbridge_text_bridge`, `droidbridge_connection`, `droidbridge_transfers`) via `dumpsys`.
  - **Not Executed (Pending Interactive Mac Counterpart):** 5/15/30-min background soak, 20/20/20 text delivery + p95/max latency, 10 background file offers, screen-off transfer SHA-256, 60-min idle battery, Mac sleep/wake, 2-Mac isolation, and R4 remote mutation acceptance (`RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED` remains `false`).
  - **Exported & Retained Desktop APKs:**
    - Latest (`sideload`): `~/Desktop/DroidBridge-Phase4-Test-v0.5.3-sideload.apk` (`versionCode = 32`, `versionName = "0.5.3"`, SHA-256 `feee40009b5b11c36269d64dd8e560f1f0e945d1dca80a2189d91f2c376d7e03`, `apksigner verify` v2 valid)
    - Standard SAF APK: `Android/app/build/outputs/apk/standard/debug/app-standard-debug.apk` (SHA-256 `c8588b97118519a68b62dfbba6e352d96a5267b58dd6e8d2b3c6efc306bb6778`)
    - Previous Desktop: `~/Desktop/DroidBridge-Phase4-Test-v0.5.2-sideload.apk`
    - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Phase 4 Physical Connectivity Recovery Verified (`0.5.2`)

- **Confirmed Feedback-Loop Root Cause & Fix (`ConnectionSupervisor.kt`, `WifiDeviceRepository.kt`, `PeerEndpointResolver.kt`):**
  - `ConnectionSupervisor` previously called `reconcileConnectivity()` inside `combine(..., wifiDeviceRepository.devices)` -> `startDiscovery()` -> `verifyAllTrustedDevices()` -> `_authStatuses` -> `devices`, creating an infinite ~20 ms discovery/verify loop that starved `NsdDiscoveryManager` and left `verifyInfo` retrying stale port `64571` instead of live mDNS port `64682`.
  - Separated connectivity reconciliation from `devices` state observation, added `isConnectivityRunning` transition guard and `startDiscovery()`/`stopDiscovery()` idempotency guards, and skipped stale `lastKnownEndpoint` when `matchingDiscovery != null`.
- **Physical Smoke Tests (`Infinix_X6871` `1206931477134931` ↔ `Pritam's MacBook Air` `fe80::1473:ded3:a5cd:74ef%wlan0:64682`):**
  - **Automatic Reconnect & 5G+Wi-Fi Coexistence:** **PASS** — Cold launch resolved live mDNS port `64682`, fell back cleanly from unreachable IPv4 `192.168.31.34:64682` to scoped IPv6 `%wlan0:64682`, and showed **`Connected`** while 5G Vo5G mobile data remained active.
  - **Wi-Fi Interruption & Recovery:** **PASS** — `adb shell cmd wifi set-wifi-enabled disabled` → `enabled` restored **`Connected`** in **`2s`** after re-enable (`10s` from disable).
  - **Browse Mac & Text Bridge:** **PASS** — `Browse Mac` loaded authorized Mac `Desktop (Read-only)` over Wi-Fi; `Text Bridge` opened connected.
  - **Background Availability FGS (`DroidBridgeConnectionService`):** **PASS** — Toggling ON started `foregroundId=4101` (`types=0x00000010` `connectedDevice`, ongoing notification with `actions=2`), persisted across 5s in the Android launcher, and stopped cleanly on toggle OFF.
  - **Not Executed:** Interactive Mac-initiated file/text push, Mac app restart, two-Mac switching, and 5/15/30-min background soak (pending counterpart interaction).
- **Automated Verification (`0.5.2`):**
  - `./gradlew assembleSideloadDebug assembleStandardDebug testSideloadDebugUnitTest testStandardDebugUnitTest lintSideloadDebug lintStandardDebug`: **PASSED** (`65` unit tests on both `sideload` & `standard` flavors including `resolveReconnectCandidates_skipsStaleLastKnownEndpointWhenMdnsResolved`, `0` failed, `0` skipped; `0` lint errors on both flavors).
  - `./gradlew connectedSideloadDebugAndroidTest`:
    - **API 26 (`DroidBridge_API26`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
    - **API 29 (`DroidBridge_API29`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
    - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
  - **Additional Physical Verification on `Infinix_X6871` (`1206931477134931`):**
    - Verified persisted `droidbridge_folder_grants.json` & `droidbridge_trusted_peers.enc` across cold restart (`am start -S`).
    - Verified manual `Reconnect` feedback (`Reconnecting…` -> `Server unavailable` -> `Reconnect`) when Mac server was offline, and confirmed clean bounded exponential backoff (`8s`, `12s`, `19s`, `24s`) in `droidbridge_w1_diag.log` with zero 20ms discovery loops.
    - Long-duration 5/15/30-min background soak, screen-off receiving, 20/20/20 text latency, 10 background offers, 60-min battery, and R4 remote mutation acceptance remain **NOT TESTED** (pending live macOS `1332993` server on the LAN).
  - **Exported & Retained Desktop APKs:**
    - Latest (`sideload`): `~/Desktop/DroidBridge-Phase4-Test-v0.5.2-sideload.apk` (`versionCode = 31`, `versionName = "0.5.2"`, SHA-256 `8b0d1f74f10c2ebbf2155c2a3949d2e33afcce770bc4c90b25f1035f184bc726`, `apksigner verify` v2 valid)
    - Standard SAF APK: `Android/app/build/outputs/apk/standard/debug/app-standard-debug.apk` (SHA-256 `58125fd165a4e98ef2042bc95c92d8026a0047cfc2835cabdb732515af442e76`)
    - Previous Desktop: `~/Desktop/DroidBridge-Phase4-Test-v0.5.1-sideload.apk`
    - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Phase 4 Connectivity Regression Root Cause & Fix (`0.5.1`)

- **Root Cause #1 — `ConnectionSupervisor` `activeNetwork` False-Negative:**
  - `ConnectionSupervisor.registerNetworkCallback()` previously checked `cm.activeNetwork` for `TRANSPORT_WIFI`/`TRANSPORT_ETHERNET`. When 5G cellular was `activeNetwork` (e.g., Wi-Fi without internet or mobile hotspot), `_isLocalNetworkAvailable` became `false`, causing `reconcileConnectivity()` to stop NSD discovery and polling even in the foreground.
  - **Fix (`ConnectionSupervisor.kt`):** Track all active Wi-Fi/Ethernet `Network`s in `localNetworks` plus `PeerEndpointResolver.captureLocalNetworkContext` local interfaces, and changed `computeShouldRunConnectivity` to `foreground || (backgroundEnabled && networkAvailable)` so foreground discovery/pairing/connectivity are never blocked by `Background Availability OFF` or cellular `activeNetwork`. Also added immediate `background_v1` heartbeat trigger for newly authenticated peers.
- **Root Cause #2 — Manual `Reconnect` & Empty-Candidate Retry (`WifiDeviceRepository.kt`, `HomeScreen.kt`, `DroidBridgeViewModels.kt`):**
  - `verifyTrustedDevice` silently dropped calls if `verifyingPeers` was busy, didn't restart NSD discovery or clear stuck `retryJobs`, didn't schedule retries when `candidateEndpoints` was empty, and gave no visible progress/failure reason.
  - **Fix:** Added `manualReconnect(macId)` (cancels old retry job, shows `"Discovering…"` / `"Reconnecting…"`, restarts NSD discovery with a bounded `1.5s` wait, prevents overlapping taps, schedules bounded retries on empty candidates, and maps concise actionable reasons: `"Network unavailable"`, `"Trusted peer not discovered"`, `"Server unavailable"`, `"Authentication rejected"`).

## Automated & Delivery Verification (`0.5.1`)

- `./gradlew assembleSideloadDebug assembleStandardDebug testSideloadDebugUnitTest lintSideloadDebug`: **PASSED** (`64` unit tests, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedSideloadDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
- **Exported & Retained Desktop APKs:**
  - Latest (`sideload`): `~/Desktop/DroidBridge-Phase4-Test-v0.5.1-sideload.apk` (SHA-256 `35cf7285025510e19ca3efb6f34bc4b5e26f16163635a6105c106e83c1fb8a14`, `versionCode = 30`, `versionName = "0.5.1"`, `minSdk = 26`, `targetSdk = 36`, `apksigner verify` v2 valid)
  - Standard SAF APK: `Android/app/build/outputs/apk/standard/debug/app-standard-debug.apk` (SHA-256 `556f3bd5a6df72c0627bdc59f469167be427c8ad81b425e7c9f9e4a767050c34`)
  - Previous Desktop: `~/Desktop/DroidBridge-Phase4-Test-v0.5.0-sideload.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Phase 4 Background Connectivity, Heartbeat (`background_v1`) & Full Shared Storage (`0.5.0`)

- **Shared Documentation Publication (`main` `5cd97ed`):**
  - Merged PR #2 (`Docs/PHASE_3_PROTOCOL.md`), PR #3 (`Docs/TEXT_BRIDGE_PROTOCOL.md`, after resolving `Docs/CHANGELOG.md`), and PR #4 (`Docs/PHASE_4_PROTOCOL.md`, `Docs/PHASE_4_ROADMAP.md`, `Docs/UI_UX_DESIGN_SYSTEM.md`, `Docs/STORAGE_AUTHORIZATION.md`, `Shared/BACKGROUND_V1_FIXTURES.json`).
- **Connection Supervisor, Foreground Service & Heartbeat (`ConnectionSupervisor.kt`, `DroidBridgeConnectionService.kt`, `DroidBridgeApiClient.kt`, `DroidBridgeNavGraph.kt`, `SettingsScreen.kt`):**
  - Replaced UI-owned `ON_STOP` polling teardown with application-scoped `ConnectionSupervisor` managing discovery, single non-duplicating polling (`2s` active / `5s` idle background), `ConnectivityManager.NetworkCallback`, bounded reconnect backoff (`1, 2, 4, 8, 16, 30s` with jitter), and `POST /v1/background/heartbeat` (`15s` interval, `45s` Connected / `45–90s` Reconnecting / `>90s` Offline / `unavailable` on explicit Stop, monotonic sequence, `401/403` immediate stop, `409` session rotation).
  - Added user-controlled `DroidBridgeConnectionService` (`foregroundServiceType="connectedDevice"`, default **OFF**, explicit Activity activation + `POST_NOTIFICATIONS` check, ongoing notification with `Open` & `Stop`, `minSdk 26`) and compact `Background Availability` switch in `SettingsScreen`.
- **Background Text Bridge Delivery (`TextBridgeRepository.kt`):**
  - Updated `pollInboxForPeer` to register received messages in memory (`registeredIds`) before sending `POST /v1/text/messages/{messageId}/ack`, allowing safe ACK retries with the same `messageId` and zero duplicate messages/notifications.
- **Optional Full Shared Storage & Distribution Flavors (`build.gradle.kts`, `src/sideload/AndroidManifest.xml`, `SharedStorageAccessPolicy.kt`, `AndroidFolderGrantStore.kt`, `AndroidRemoteFsRelay.kt`, `PhoneStorageAccessScreen.kt`):**
  - Added `standard` (SAF-only, no `MANAGE_EXTERNAL_STORAGE`) and `sideload` (`MANAGE_EXTERNAL_STORAGE` personal-use opt-in) product flavors preserving `com.droidbridge.android`, `minSdk 26`, and signing compatibility.
  - Added `shared_storage` / `selected_folder` grant scope, strict exclusion of `Android/data`, `Android/obb`, system directories, dotfile secrets, symlinks, and special files, while keeping `RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED = false` until cross-platform R4/B3 gates pass.

## Automated & Physical Verification (`0.5.0`)

- `./gradlew assembleSideloadDebug assembleStandardDebug testSideloadDebugUnitTest lintSideloadDebug`: **PASSED** (`63` unit tests including `Phase4BackgroundAndStorageTest`, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedSideloadDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** Installed `v0.5.0-sideload` (`versionCode = 29`) in place via `adb install -r` preserving app data; visually verified `Home`, `History` (directional icons + status dots), and `Settings` (`Background Availability` off by default). Live MacBook Air `background_v1` interoperability, 5/15/30-min background, 20/20/20 text, 10 file offers, and 60-min battery tests remain pending running macOS `background_v1` server on the LAN.
- **Exported & Retained Desktop APKs:**
  - Latest (`sideload` personal-use): `~/Desktop/DroidBridge-Phase4-Test-v0.5.0-sideload.apk` (SHA-256 `aeff6d49a65640e7a20a38255a583ca582bc4501d64f4d98e54824263a229c55`, `versionCode = 29`, `versionName = "0.5.0"`, `minSdk = 26`, `targetSdk = 36`, `apksigner verify` v2 valid)
  - Standard SAF APK (local build output): `Android/app/build/outputs/apk/standard/debug/app-standard-debug.apk` (SHA-256 `d8aec9ad33260310ce2751865c947222236f37d525aad23a7f70890f92e8ad86`)
  - Previous Desktop: `~/Desktop/DroidBridge-Phase3-Test-v0.4.15.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Final History Refinement & Phase 4 Status (`0.4.15`)

- **Background Disconnection Root Cause & Phase 4 Authorization Status:**
  - Verified in `DroidBridgeNavGraph.kt` (`ON_STOP` lifecycle observer): switching apps or locking the screen stops `wifiTransferCoordinator.stopForegroundPolling()` and `wifiDeviceRepository.stopDiscovery()`, so `/v1/offers`, `/v1/text/inbox`, and `/v1/fs/android/commands` are not polled while backgrounded or screen-locked.
  - Checked `origin/main` (`Docs/`), `origin/dev/macos`, and remote branches: no Master Control-approved Phase 4 specification or roadmap has been published yet (and `PR #2` `f8e846b` + `PR #3` `edc16b0` remain `OPEN`). Per governance, no unauthorized Phase 4 background services, wake locks, or invented shared contracts were activated.
- **Final History Refinement (`DroidBridgeComponents.kt`, `LiquidGlassUiRefinementTest.kt`):**
  - Replaced repetitive status text inside `HistoryRow` with subtle `8.dp` colored status dots (`success` green for Completed, `tertiaryText` grey for Cancelled, `error` red for Failed, `warning` amber for Preparing/In progress/Cancelling) while preserving complete status text in the detail dialog and in `semantics { contentDescription = statusLabel }`.
  - Added compact directional icons (`CallMade` for Sent, `CallReceived` for Received) inside every row, including under the `All` filter.

## Automated & Delivery Verification (`0.4.15`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`57` unit tests, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`26` tests including `historyRow_showsStatusDotSemanticsAndFullStatusInDetails`, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`26` tests, `0` failed, `0` skipped).
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.15.apk` (`SHA-256` `112b07e16a6c8d84a7e15911b28d6909aef37e7926fbb5e014b8ce7162ebb5fd`, `versionCode = 28`, `versionName = "0.4.15"`, `minSdk = 26`, `targetSdk = 36`, `apksigner verify` v2 valid)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.14.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Liquid Glass Production UI Refinement (`0.4.14`)

- **Home Screen Refinement (`HomeScreen.kt`, `DroidBridgeComponents.kt`):**
  - Enforced exact equal measured height & width on `Browse Mac` and `Share Phone Folders` tiles using `IntrinsicSize.Max`, `fillMaxHeight()`, and `minLines = 2` on titles so icons, titles, and subtitles align cleanly even at 1.3x accessibility font scaling.
  - Grouped `Recent Activity` inside a compact `LiquidGlassSurface` card with subtle dividers, per-row transfer time, thumbnails when available, and bottom scroll clearance above the floating navigation bar.
- **History Compact Activity Timeline (`HistoryDateGrouping.kt`, `HistoryScreen.kt`, `DroidBridgeNavGraph.kt`, `TransferHistoryStore.kt`):**
  - Replaced per-timestamp headers and individual outlined cards with local calendar-date grouping (`Today`, `Yesterday`, and localized medium dates) inside grouped `LiquidGlassSurface` containers with subtle `HorizontalDivider`s.
  - Added individual transfer time and image thumbnails inside each compact row; moved `Clear History` (with explicit confirmation that never deletes files) to the TopAppBar 3-dot overflow menu.
- **Settings Information Architecture (`SettingsScreen.kt`):**
  - Replaced the inline editable text field with a compact read-only Device Identity card (`This Device` + Edit icon opening a focused `Rename Device` dialog).
  - Replaced stacked radio buttons with a compact 3-option segmented Appearance selector (`Light`, `Dark`, `System` with sun/moon/auto icons).
  - Replaced large button cards with a compact `Receiving Destination` row, two equal-height `Storage Access` (`N shared`) & `Trusted Devices` (`N paired`) shortcut tiles, a real Android `Notifications` settings row (`ACTION_APP_NOTIFICATION_SETTINGS`), and a compact `About DroidBridge` row opening a dedicated About modal plus subtle version footer.

## Automated & Physical Verification (`0.4.14`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`57` unit tests including `HistoryDateGroupingTest`, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`25` tests including `LiquidGlassUiRefinementTest`, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`25` tests, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`25` tests, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** Installed `v0.4.14` (`versionCode = 27`) in place via `adb install -r`; visually inspected physical screenshots at `1.0x` and `1.3x` font scaling (`Home`, `History`, `Settings` top & bottom).
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.14.apk` (`SHA-256` `1073f9e2eb526b324fa971a86c3bdeabb1055364ceb5b6b6a8d5ada460cd5046`, `versionCode = 27`, `versionName = "0.4.14"`, `minSdk = 26`, `targetSdk = 36`, `apksigner verify` v2 valid)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.13.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Concept 02 — Liquid Glass Production UI Redesign (`0.4.13`)

- **Central Liquid Glass Design System (`Color.kt`, `Shape.kt`, `Type.kt`, `LiquidGlass.kt`):**
  - Replaced olive-tinted dark surfaces with neutral midnight-black/graphite Liquid Glass tokens (`#101115` background, `#1C1E23` surface, `#292D33` elevated surface, `#353B43` glass surface, `#D0DDBA`/`#B8CD97` sage accents, `#F5F5F7`/`#B9BDC7`/`#858C98` text hierarchy, `#393E46` border, `#D8B66E` folder gold, `#91C988` success, `#EF8989` error) plus refined Light theme tokens.
  - Added `LiquidGlassSurface` (cached linear/radial gradient glass fill + top-edge specular border), `SageCapsuleButton`, `LiquidGlassDestructiveButton`, and `DroidBridgeBrandMark`.
- **Redesigned Screens & Navigation (`DroidBridgeNavGraph.kt`, `HomeScreen.kt`, `TextBridgeScreen.kt`, `PhoneStorageAccessScreen.kt`, `SettingsScreen.kt`, `HistoryScreen.kt`, `SendFilesScreen.kt`, `IncomingTransferOfferCard.kt`, `DroidBridgeComponents.kt`):**
  - **Home & Navigation:** Added `DroidBridgeBrandMark` in the TopAppBar, floating rounded graphite-glass bottom navigation bar (`cornerRadius = 26.dp`), glass `SendFilesHeroCard` with sage glow/wave + circular Send button, `Text Bridge` tile, equal-height `Browse Mac` & `Share Phone Folders` tiles, and `Recent Activity` with `See All` (`HomeViewModel` exposes `transferRepository.history.take(2)`).
  - **Text Bridge:** Glass device selector, glass multiline composer with `Paste` + sage `Send` capsule, sage `SentTextBubble`, and glass `ReceivedTextCard` with `Copy`.
  - **Phone Storage Access, Devices, History, Settings, Send Files & Incoming Offers:** Upgraded to `LiquidGlassSurface` cards, capsule pill filters (`All`, `Sent`, `Received` in `History`), and `LiquidGlassDestructiveButton("Revoke All Access")` while preserving all W1/W2/W3/Phase 3 security gates (`RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED = false`).

## Automated & Physical Verification (`0.4.13`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`55` unit tests, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`21` tests, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`21` tests, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`21` tests, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** Installed `v0.4.13` (`versionCode = 26`) in place via `adb install -r`; visually inspected physical screenshots of `Home` (`Pritam's MacBook Air` Connected, untruncated `Share Phone Folders`, `Recent Activity`), `Devices`, `History`, `Settings`, `Text Bridge`, `Browse Mac`, and `Phone Storage Access` (`media` & `DCIM`).
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.13.apk` (`41M`, SHA-256 `35089b895fd66b2f7a90062f9dc858f18b74bb693c39d75555e8c00ae7fc22f2`, `versionCode = 26`, `versionName = "0.4.13"`, `minSdk = 26`, `targetSdk = 36`, debug-signed, `apksigner verify` v2 valid)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.12.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## High-Fidelity Production UX, Grant Sync Mutex & SAF Write Prep (`0.4.12`)

- **Real-Time Grant Sync Ordering (`WifiTransferCoordinator.kt`):** Added `grantSyncMutex` serializing `syncRemoteGrantsNow(pairId)` and `relayPollingJob`'s `syncGrantsForPeer(peer)` so rapid add/remove/toggle updates never race out of order on `PUT /v1/fs/android/grants`.
- **SAF Write Permission Prep (`AndroidFolderGrantStore.kt`, `RemoteFsSecurityGate.kt`):** Updated `takePersistablePermission` to persist both `FLAG_GRANT_READ_URI_PERMISSION` and `FLAG_GRANT_WRITE_URI_PERMISSION` when offered by the SAF provider while keeping `access = "read_only"` and `allowDelete = false` by default (`RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED` remains `false` while `PR #2` is `OPEN`).
- **High-Fidelity Production Components & UX (`DroidBridgeComponents.kt`, `HomeScreen.kt`, `PhoneStorageAccessScreen.kt`, `SettingsScreen.kt`):** Added reusable `SectionHeader`, `StatusPill`, and `ActionTile` design components; upgraded `Home` with `Text Bridge` and `File Access` (`Browse Mac` | `Share Folders`) action tiles; added `No Access` / `Selected Folders` `StatusPill` to `Phone Storage Access`; added foreground-availability explanation to `Settings` (explaining 3–4 min background disconnect occurs because `ON_STOP` stops foreground polling and Phase 4 background service is not yet published/authorized).

## Automated & Physical Verification (`0.4.12`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`55` unit tests, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`21` tests, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`21` tests, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`21` tests, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** Installed `v0.4.12` (`versionCode = 25`) in place via `adb install -r` (`1878 ms` cold launch); visually verified `Home`, `Phone Storage Access` (`2 folders shared • Synced with Mac`, `Selected Folders` pill, `media` & `DCIM`), `Devices`, `History`, and `Settings` screenshots.
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.12.apk` (`41M`, SHA-256 `f6b19eaf203e21b107805d03d8796f6c99da7d21885a2c58674be20678bd3401`, `versionCode = 25`, `versionName = "0.4.12"`, `minSdk = 26`, `targetSdk = 36`, debug-signed)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.11.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Production UX Overhaul, Share Menu Fix, Folder Sync & Connectivity (`0.4.11`)

- **Android Folder Sharing Root Cause & Fix (`ProtocolJsonParser.kt`, `WifiTransferCoordinator.kt`, `AndroidRemoteFsRelay.kt`):**
  - `ProtocolJsonParser.strictJson` lacked `encodeDefaults = true`, causing `PUT /v1/fs/android/grants` to omit `"v":1` and `"allowDelete":false`; macOS `StrictJSONCodec` rejected every sync with `400 Malformed Android grants JSON.`. Added `encodeDefaults = true` and verified `"v":1` + `"allowDelete":false` in `encodeAndroidGrantsSync_includesVersionAndAllowDeleteDefaults`.
  - Keyed `syncedRelayPeers` by `"${pairId.lowercase()}@${host}:${port}"`, evicted on any `pollAndHandleOnce` failure, and surfaced live `PeerGrantSyncStatus` (`Synced with Mac` / `Syncing with Mac…` / `Sync failed` + `Retry`) in `PhoneStorageAccessScreen`.
- **Share Menu Regression Root Cause & Fix (`DroidBridgeNavGraph.kt`, `SendFilesScreen.kt`, `DroidBridgeViewModels.kt`):**
  - `SendFilesScreen` previously auto-launched `OpenMultipleDocuments` over shared files when `hadIncomingShare` evaluated false or `SendFiles` was already open, hiding the shared file behind the system picker until Back was pressed. Split navigation to `send_files?autoPick={autoPick}` (`autoPick=true` from Home, `autoPick=false` from Share Menu) and added `isResolvingShare` loading state.
- **Idle Wi-Fi Connectivity (`WifiDeviceRepository.kt`):** Updated `scheduleBoundedReconnect` to keep retrying every `20s` while foreground discovery is active instead of stopping permanently after 27s.
- **Production UX (`HomeScreen.kt`, `PhoneStorageAccessScreen.kt`):** Added `File Access` grouping (`Browse Mac` | `Share Folders`) on Home, `Text Bridge` shortcut, and shortened `"Add Multiple Folders"` to `"Add Multiple"` (unclipped) on `Phone Storage Access`.

## Automated & Physical Verification (`0.4.11`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`55` unit tests, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`21` tests, `0` failed, `0` skipped — pre-`encodeDefaults` 1-line JSON fix; API 37 re-verified post-fix).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`21` tests, `0` failed, `0` skipped — pre-`encodeDefaults` 1-line JSON fix; API 37 re-verified post-fix).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`21` tests, `0` failed, `0` skipped — re-verified after final edit).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - Installed `v0.4.11` (`versionCode = 24`) in place via `adb install -r`; cold-launched (`711–1481 ms`).
  - Verified `Home` (`Pritam's MacBook Air` `Connected`), `Browse Mac` (`Desktop` `Read-only`), `ACTION_SEND` `image/jpeg` (`Selected Files (1)` immediately without Back), and `Phone Storage Access` (`1 folder shared • Synced with Mac`, `media` `Read-only`, `Add Multiple`, `Revoke All`).
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.11.apk` (`41M`, SHA-256 `b47172c242a677b7f192efc6eba149e9960c8af010d4904498efb1d3f3de1eab`, `versionCode = 24`, `versionName = "0.4.11"`, `minSdk = 26`, `targetSdk = 36`, debug-signed)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.10.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Critical Android Folder Sharing & Remote Browse Fix (`0.4.10`)

- **Root Cause #1 — UI Grant Filter Key Omission (`PhoneStorageAccessScreen.kt`, `DroidBridgeViewModels.kt`):** `droidbridge_folder_grants.json` on `Infinix_X6871` already persisted the `DCIM` SAF grant (`pairId: 6c36cef5-0c32-417e-9ec4-edc6acda89c7`), but `SettingsViewModel.initialValue` omitted `pairIdsByMacId` and `PhoneStorageAccessScreen` omitted `uiState.pairIdsByMacId` from `remember(...)` keys, causing `macGrants` to stay cached as `emptyList()` (`"No access — no folders shared"`) across navigation and screen transitions. Fixed both `SettingsViewModel.initialValue` (`buildPairIdMap`) and `PhoneStorageAccessScreen` `remember` keys, plus added `storageErrorMessage` surfacing in `SettingsViewModel.addFolderGrant`.
- **Root Cause #2 — Relay Grant Sync Retry (`WifiTransferCoordinator.kt`):** `syncedRelayPeers.add(key)` previously marked a peer as synced before checking whether `remoteFsRelay.syncGrantsForPeer(peer)` succeeded, preventing automatic retry of `PUT /v1/fs/android/grants` after transient connection errors. Updated `startForegroundPolling` to mark `syncedRelayPeers` only when `syncGrantsForPeer(peer)` returns `true`.

## Automated & Device Verification (`0.4.10`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`54` unit tests run, `0` failed, `0` skipped; `0` lint errors), including `folderGrantStore_persistsGrantsAcrossStoreReload`.
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`20` tests, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`20` tests, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`20` tests, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** Installed `v0.4.10` (`versionCode = 23`) in place via `adb install -r` (preserving `droidbridge_folder_grants.json` `DCIM` grant, pairing, and history) and cold-launched (`2222 ms`); live interactive verification awaits unlocking the phone pattern lock.
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.10.apk` (`41M`, SHA-256 `b72005d6a558b9f214aab051d8478d52210703032a5b36512bd86b40094ec08a`, `versionCode = 23`, `versionName = "0.4.10"`, `minSdk = 26`, `targetSdk = 36`, debug-signed)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.9.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Core Transfer Fix, Text Notifications, & UX Polish (`0.4.9`)

- **Android-to-Mac File Sending & Status (`DroidBridgeComponents.kt`, `LocalFilePreparer.kt`):** Fixed `ActiveTransferCard` to render `transfer.speedLabel` during `TransferStatus.PREPARING` (showing `"Waiting for Mac approval…"` instead of hardcoded `"Preparing…"`). Added automatic staging of transient non-MediaStore/non-SAF `ACTION_SEND` URIs (`<= 64 MiB`) in `LocalFilePreparer` so short-lived share grants cannot expire before `PUT` upload. Physical reproduction on `Infinix_X6871` confirmed live `248.0 KB` `temp_Screenshot_20261215-215801.jpg` upload completed to `Pritam's MacBook Air` once approved (earlier `21:58`/`22:03` failures were `ConnectException` on unreachable IPv4 `192.168.31.182` before scoped IPv6 fallback).
- **Text Bridge Notifications (`TransferNotificationManager.kt`, `TransferNotificationActionReceiver.kt`, `AppContainer.kt`, `DroidBridgeNavGraph.kt`):** Added `CHANNEL_TEXT_BRIDGE` (`VISIBILITY_PRIVATE`, `"New text received"`, deduplicated by `(pairId, messageId)`) when `Text Bridge` is not visible, with immutable `Copy Text` (revalidating pair trust & message identity; falls back to opening `Text Bridge` if clipboard write is background-restricted) and `Open` actions, plus automatic cancellation on screen entry, deletion, clear, or pair revocation.
- **Phone Storage Access UX (`PhoneStorageAccessScreen.kt`, `DroidBridgeNavGraph.kt`):** Set explicit `"Phone Storage Access"` and `"Browse Mac"` top-bar titles, replaced `"Guided Multi-Folder"` with `"Add Multiple Folders"`, simplified non-technical storage privacy copy, and added confirmation dialog before removing individual folder grants.

## Automated & Device Verification (`0.4.9`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`53` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`20` instrumentation tests run, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`20` instrumentation tests run, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`20` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** Installed `v0.4.9` (`versionCode = 22`) in place via `adb install -r` (preserving pairing and data), cold-launched (`1433 ms`), and verified updated `Phone Storage Access` screen via screenshot.
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.9.apk` (`41M`, SHA-256 `ef43ab9d3dd73c5b390bbf98e28214f9bc660e10faacc069ac8ff157b1a4500c`, `versionCode = 22`, `versionName = "0.4.9"`, `minSdk = 26`, `targetSdk = 36`, debug-signed)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.8.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Text Bridge Implementation (`0.4.8`)

- **Shared Contract & Fixtures (`PR #3`, `Docs/TEXT_BRIDGE_PROTOCOL.md`, `Shared/TEXT_BRIDGE_FIXTURES.json`, `Docs/TEXT_BRIDGE_ROADMAP.md`):** Published additive `text_bridge_v1` capability, `POST /v1/text/messages`, `GET /v1/text/inbox`, `POST /v1/text/messages/{messageId}/ack`, 64 KiB UTF-8 limit, 50 pending/pair, 10-minute expiry, ~2s foreground polling, and privacy guarantees.
- **Android Engine & Foreground Polling (`TextBridgeModels.kt`, `TextBridgeApiClient.kt`, `TextBridgeRepository.kt`, `WifiTransferCoordinator.kt`, `WifiDeviceRepository.kt`):** Added capability parsing (`supportsTextBridge`), pinned-TLS HTTPS client, memory-only recent received store (max `20` entries, deduplicated by `(pairId, messageId)`), ~2s foreground inbox polling + ack, and immediate `clearForPair(pairId)` on pairing revocation.
- **UI & Share Menu Intake (`TextBridgeScreen.kt`, `TextBridgeViewModel.kt`, `HomeScreen.kt`, `ShareIntentParser.kt`, `AppContainer.kt`, `DroidBridgeNavGraph.kt`):** Added `TextBridge` screen with trusted-Mac selector, multiline editor + UTF-8 byte counter, always-visible `Paste`/`Clear`/`Send Text`, `Sending`/`Delivered`/`Failed` states, received list with `Copy`, expandable previews, delete, `Clear All`, Home shortcut, and `ACTION_SEND` `text/plain` `EXTRA_TEXT` prefill (preserving `EXTRA_STREAM` file-sharing priority).

## Automated & Device Verification (`0.4.8`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`53` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`19` instrumentation tests run, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`19` instrumentation tests run, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`19` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** Installed `v0.4.8` in place via `adb install -r` (preserving app data and pairing), launched (`1618 ms` cold start), and verified `Pritam's MacBook Air` in `Connected` state on `Home`. Verified `ACTION_SEND` `text/plain` `EXTRA_TEXT` prefill (`"Namaste_DroidBridge"`, `19 / 65,536 bytes`) on `TextBridgeScreen`, legacy-peer guard (`"Pritam's MacBook Air has not enabled Text Bridge yet."`), `Phone Storage Access` layout (`Add Folder`, `Guided Multi-Folder`, SAF notice), and `Browse Mac` entry against live mDNS-advertised `Pritam's MacBook Air`.
- **Emulator UI & Share Intent Verification (`emulator-5554`):** Verified `ACTION_SEND` `text/plain` `EXTRA_TEXT` prefill on `TextBridgeScreen` via screenshot.
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.8.apk` (`41M`, SHA-256 `0924e1240f278216a393364a914bb64726915663bd82d3fb7d25b78d48e1838a`, `versionCode = 21`, `versionName = "0.4.8"`, `minSdk = 26`, `targetSdk = 36`, debug-signed)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.7.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Remaining Blockers

- **macOS `text_bridge_v1` Server Pending:** `origin/dev/macos` (`d1e6f14`) has prepared local Text Bridge UI/store but does not yet advertise `text_bridge_v1` or implement `/v1/text/*`; physical bidirectional Text Bridge interoperability awaits macOS TB-3 server implementation.
- **Interactive Physical Acceptance Pending:** Interactive physical validation of `Browse Mac` folder contents/downloads, `Phone Storage Access` SAF folder grant flow, global incoming dialogs, notification actions, and W2/W3/W4/R4 edge cases on `Infinix X6871` remains pending live user/macOS interaction.
- **PR #2 & PR #3 Merge + Phase 4:** `PR #2` (`f8e846b`) and `PR #3` (`edc16b0`) remain `OPEN` into `main`; no Phase 4 specification is published in `Docs/` yet (no unauthorized Phase 4 background services enabled).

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
