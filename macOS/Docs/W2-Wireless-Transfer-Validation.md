# DroidBridge macOS — W2: Secure Wireless File Transfer Validation

- **Milestone:** W2 (Bidirectional Encrypted Wireless File Transfer)
- **Branch:** `dev/macos`
- **Protocol Baseline:** [`Docs/PROTOCOL.md`](../../Docs/PROTOCOL.md) v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`) & [`Shared/WIFI_V1_FIXTURES.json`](../../Shared/WIFI_V1_FIXTURES.json)
- **Android Cross-Platform Checkpoint (`origin/dev/android`):** Reviewed `Android/DEVELOPMENT_STATUS.md` (`acc41a018eadf4a2e0375204874a1129bb585de0` — W1 `0.1.5` ready; `DroidBridgeApiClient.kt` only exposes `POST /v1/pair`, `GET /v1/info`, `DELETE /v1/pairing`, and Android notes live W2 endpoints remain gated on W1 physical acceptance).
- **Prompt 15A Live Interop Root Cause (`PID 73092` `OSLog`):** Pairing completed (`pairId=01f0b603-6aed-4b26-94ff-472219b081e0`) and `Authenticated GET /v1/info 200 OK on port 64322` succeeded, while zero `GET /v1/offers` or W2 requests arrived from Android `0.1.5`. Zero macOS wire-format defects found on `GET /v1/offers`; `"Waiting on Phone"` with `0` bytes transferred is an Android-side dependency pending W2 client deployment on `dev/android`.
- **W2 Status:** **PARTIAL** (Complete macOS W2 protocol server, bounded streaming `PUT`/`GET`, SHA-256 verification, staging/cleanup, collision-free `Keep Both` publishing, path-traversal/symlink/storage guards, concurrency & 10m/60s timeouts, segmented Connection UX & waiting/outcome states, unified UI/queue/history integration, and `22/22` Core + `31/31` App automated tests **PASS**; live physical Android–macOS W2 transfer interoperability remains **NOT TESTED** awaiting Android W2 client endpoints)

---

## 1. Implemented Architecture (`macOS/`)

Kept transport-isolated inside **`DroidBridgeWiFi`** (`macOS/DroidBridgeCore/Sources/DroidBridgeWiFi/`) and bridged cleanly into `DroidBridgeApp` without modifying USB/MTP (`DroidBridgeTransfer` / `CMTPBridge`):

1. **W2 Protocol Models & Validation ([`WiFiProtocolModels.swift`](../DroidBridgeCore/Sources/DroidBridgeWiFi/WiFiProtocolModels.swift)):**
   - Added `WiFiTransferState` (`pending`, `accepted`, `transferring`, `completed`, `rejected`, `cancelled`, `failed`, `expired`), request/response DTOs matching Protocol v1.0 §4–§8, strict validation rejecting empty batches, `>1000` files, relative path depth `>32`, traversal segments (`..`, `/`, `\`, `\0`, `""`), duplicate `fileId`s, duplicate case-insensitive relative paths, and float `sizeBytes`.
2. **Transfer Coordinator & Bounded Streaming Precomputation ([`WiFiTransferCoordinator.swift`](../DroidBridgeCore/Sources/DroidBridgeWiFi/WiFiTransferCoordinator.swift)):**
   - `WiFiFileManifestBuilder`: walks files and recursive folders up to depth `32` / `1000` files, rejects symlinks, snapshots `(sizeBytes, mtime)`, and precomputes `CryptoKit.SHA256` using bounded `128 KiB` reads without loading entire files into RAM.
   - `WiFiTransferCoordinator`: enforces pair scoping (`404 NOT_FOUND`), max `2` concurrent batches per pair / `4` per Mac (`503 UNAVAILABLE`), `1` active file stream per batch (`409 CONFLICT`), `10`-minute pending/accepted idle timeout (`410 EXPIRED`), idempotent create/decision/receipt/complete/cancel (`409 CONFLICT` on mismatched repeats), `507 INSUFFICIENT_STORAGE`, private staging (`~/Library/Application Support/DroidBridge/WiFiStaging/<transferId>/<fileId>.part`, `0600`), symlink-safe relative path publishing, and `Keep Both` (`filename (1).ext`) collision handling without silent overwrites.
   - Preserves previously published verified files while deleting only incomplete `.part` files upon mid-transfer disconnect or batch cancellation.
3. **NIO / Network Binary Streaming Server ([`WiFiDiscoveryAndServer.swift`](../DroidBridgeCore/Sources/DroidBridgeWiFi/WiFiDiscoveryAndServer.swift)):**
   - Wired authenticated W2 routes (`POST /v1/transfers`, `GET /v1/offers`, `GET /v1/transfers/{id}`, `POST /v1/transfers/{id}/decision`, `POST /v1/transfers/{id}/files/{fileId}/receipt`, `POST /v1/transfers/{id}/complete`, `POST /v1/transfers/{id}/cancel`, `POST /v1/transfers/{id}/fail`).
   - Added serialized backpressure streaming (`PUT /v1/transfers/{id}/files/{fileId}` writing chunks directly to `.part` on `streamIOQueue`; `GET /v1/transfers/{id}/files/{fileId}` pumping `128 KiB` chunks on `.contentProcessed`), zero-byte & `>4 GiB`-safe byte accounting, `60 s` stream idle watchdog cleanup, and mid-stream source-change detection.
4. **Native Desktop UI, Connection UX & Queue Integration (`macOS/DroidBridgeApp/`):**
   - [`IncomingWiFiOfferSheet.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/IncomingWiFiOfferSheet.swift): themed batch approval dialog (`phoneName`, file list & sizes, authorized Mac folder picker, free space check, `Keep Both` notice, **Decline** & sage-green **Accept & Save**).
   - [`WiFiManager.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/WiFiManager.swift), [`AppViewModel.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/AppViewModel.swift), [`ContentView.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/ContentView.swift), [`TransfersView.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/TransfersView.swift): replaced the dropdown with `TransportSegmentedControl` (`USB` | `Wi-Fi` with clear status dots, USB priority on initial availability, automatic fallback to reachable Wi-Fi, preserved manual selection, and active-transfer switch lock); removed redundant header controls and hid unsupported remote browsing controls in Wi-Fi mode until W3; added offer-poll & idle-expiration tracking, real waiting spinner (no fake `.pending` 0% progress bar) with friendly keep-app-open hint, and explicit dismissible `Declined`, `Timed Out`, `Disconnected`, and `Cancelled` states alongside live `MiB/s` + ETA progress and `TransferHistoryEntry` **Show in Finder** records.

---

## 2. Automated Verification vs Cross-Platform Hardware Status

### Local Automated Tests (`swift test`, Pinned Loopback TLS)
- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** — `22/22` tests across `3` suites (`1.080 s`):
  - `DroidBridgeTransfer Unit Tests` (USB regression): `11/11` **PASS** (`0.016 s`).
  - `DroidBridgeWiFi W1 Protocol, Security & Pairing Tests`: `7/7` **PASS** (`1.079 s`).
  - `DroidBridgeWiFi W2 Transfer, Streaming, Security & Recovery Tests` ([`WiFiW2Tests.swift`](../DroidBridgeCore/Tests/DroidBridgeWiFiTests/WiFiW2Tests.swift)): `4/4` **PASS** (`1.010 s`):
    - Depth `32` vs `33`, `1000` vs `1001` files, duplicate file IDs/paths, symlink rejection, streaming `320 KiB` SHA-256 precomputation.
    - Live HTTPS `phone_to_mac`: `POST /v1/transfers` idempotency (`201`) & conflict (`409`), pair scoping (`404`), bad digest (`422`) `.part` cleanup, collision-safe `Keep Both` (`example (1).txt`), re-`PUT` overwrite prevention (`409`), `0`-byte + `300 KiB` streaming, and `/complete` (`200`) staging cleanup.
    - Live HTTPS `mac_to_phone`: `GET /v1/offers`, idempotent/conflicting `POST /decision`, streamed download byte-for-byte SHA-256 verification (`0`-byte + `310 KiB`), invalid receipt (`422`), valid receipt (`200`), and `/complete`.
    - Security & Recovery: `507 INSUFFICIENT_STORAGE`, partial batch mid-stream TCP drop cleanup preserving verified file #1, idempotent `POST /cancel` (`200`), max 2 batches/pair (`503 UNAVAILABLE`), `10`-minute idle expiration (`expired`), and revoked token rejection (`401`).
- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** — `22/22` tests across `3` suites (`1.185 s`), including `WiFiDiscoveryAndServer` offer-poll request callback and `WiFiTransferCoordinator.expireIdleBatchesIfNeeded()` alongside pinned TLS/auth, streaming/SHA-256/collision/cancellation/security checks.
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** — `31/31` tests across `2` suites (`1.453 s`), including `wifiW2AppViewModelAndQueueIntegration` and `transportAutoSelectionManualLockAndOutcomeStates` (verifying reachable Wi-Fi auto-select, USB priority, manual lock, active-transfer lock, and `.rejected` `"Transfer Declined"` outcome state).
- **Dev App Launch (`./macOS/DroidBridgeApp/open_w1_dev.sh --rebuild`):** **PASS** — `1.2.0-w2-dev` (`PID 75944`) built cleanly (`58.25s`) and launched while preserving `/Applications/DroidBridge.app` (`1.0.2` Build `3`).

### Cross-Platform Hardware Status (Distinguished from Automated Tests)
- **Live Android–macOS W2 Physical File Transfer (`Infinix GT 20 Pro`):** **NOT TESTED** — live `OSLog` confirmed `0.1.5` (`acc41a0`) sent `GET /v1/info 200 OK` after pairing while sending zero `GET /v1/offers` requests; physical transfers await Android W2 client endpoints (`POST /v1/transfers`, `GET /v1/offers`, streaming `PUT`/`GET`, `/receipt`, `/complete`) on `dev/android`.
- **USB Regression & W1 Pairing Hardware Gate:** W1 COMPLETE (`f2f181c`), USB core/GUI regression intact (`11/11` Core + `31/31` App tests pass).

---

## 3. Blockers & Next Steps
- **Blocker:** Physical W2 cross-platform testing depends on Android W2 client implementation on `dev/android` (currently `0.1.5` `acc41a0`, W1-only routes in `DroidBridgeApiClient.kt`).
- **Next Authorized Steps:** Synchronize W2 Android interoperability tests once Android W2 client is deployed to `Infinix GT 20 Pro`, before W3 (App-wide drag-and-drop/copy-paste & Share Menu).
