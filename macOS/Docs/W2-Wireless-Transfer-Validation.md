# DroidBridge macOS — W2: Secure Wireless File Transfer Validation

- **Milestone:** W2 (Bidirectional Encrypted Wireless File Transfer)
- **Branch:** `dev/macos`
- **Protocol Baseline:** [`Docs/PROTOCOL.md`](../../Docs/PROTOCOL.md) v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`) & [`Shared/WIFI_V1_FIXTURES.json`](../../Shared/WIFI_V1_FIXTURES.json)
- **Android Cross-Platform Checkpoint (`origin/dev/android`):** Reviewed `Android/DEVELOPMENT_STATUS.md` (`11e4710` — Android `0.3.2`, `versionCode = 12` on `Infinix X6871`, adding Gallery Share Menu (`0.3.0`), UX refinements (`0.3.1`), and startup concurrency/staging hardening (`0.3.2`); multi-file/Files-app Share Menu, collision/cancel/interrupt runs, and W4 multi-MacBook hardware tests remain open).
- **Phase 3 Spec Check (`origin/main` vs `origin/docs/phase3-protocol`):** `origin/main` remains at `9a1a93d` (`Docs/PROTOCOL.md` v1.0). A separate unmerged branch `origin/docs/phase3-protocol` (`6bef54a`) contains draft/PR `Docs/PHASE_3_PROTOCOL.md` v1.1 (`list`, `stat`, `thumbnail`, `download`, `upload`, `mkdir` — no `rename`/`delete`) and `Docs/PHASE_3_ROADMAP.md` (gating Phase 3 release on W2/W3/W4 acceptance), with no Phase 3 test fixtures in `Shared/` and zero Phase 3 endpoints in Android `0.3.2`.
- **Phase 2 Status:** **PARTIAL** (`22/22` Core + `33/33` App automated tests **PASS**; Mac↔Android transfer, Accept & Save, wireless drag-and-drop, and Android Gallery Share Menu baseline **PASS**; remaining interactive single/multi-device Phase 2 hardware checks grouped below).
- **Phase 3 Readiness:** **BLOCKED** at Master Control `origin/main` merge/fixtures, remaining Phase 2/W4 acceptance gates, and Android `dev/android` Phase 3 implementation boundary.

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
4. **Native Desktop UI, Connection UX, Wireless Drop/Clipboard & Queue Integration (`macOS/DroidBridgeApp/`):**
   - [`IncomingWiFiOfferSheet.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/IncomingWiFiOfferSheet.swift): redesigned clean native approval sheet (`From <phoneName>`, primary filename + file count + total size, compact expandable disclosure list for `>1` files, destination summary with `Change` button, `Decline` & sage-green `Accept & Save`, zero technical copy, dismissing only after valid `resolveIncomingOffer` acceptance so `.accepted` progress appears immediately).
   - **Keychain Signing Investigation:** Audited all `SecItem`/`SecKey`/`SecIdentity`/`NWProtocolTLS` paths (`WiFiCryptoAndKeychain.swift`, `TrustedDeviceStore.swift`, `WiFiDiscoveryAndServer.swift`, `security find-identity` -> `0 valid identities`). `TrustedDeviceStore.authenticate` uses memory cache only (zero Keychain reads/writes per request) and startup only reads public key/ref without signing. Signing prompts during transfers occur from: (1) rebuilt ad-hoc binaries changing `cdhash` (`TeamIdentifier=not set`), where Login Keychain defers the ACL check until the first TLS `CertificateVerify` handshake during active Wi-Fi traffic, and (2) on the same binary, clicking **Allow** (single sign) instead of **Always Allow** across fresh TLS connections (`tls_tickets_enabled = false` must stay `false` because Android `PeerPinnedTls.verifyPeerSession` inspects `session.peerCertificates` directly; Android `0.2.1` now pools OkHttp TLS connections to minimize handshakes). Private-key security and existing trust records were preserved untouched.
   - [`WiFiManager.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/WiFiManager.swift), [`AppViewModel.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/AppViewModel.swift), [`ContentView.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/ContentView.swift), [`TransfersView.swift`](../DroidBridgeApp/Sources/DroidBridgeApp/TransfersView.swift):
     - Added compact `TransportSegmentedControl` (`USB | Wi-Fi`) with independent genuine-connection dots (`palette.success` green when actually connected, grey when disconnected or saved pairing alone, clear contrasting ring inside the sage-green selection pill), USB initial priority with reachable Wi-Fi fallback, manual choice lock, and active-transfer switching lock.
     - Enabled Mac pane & Finder drag-and-drop (`.copy`-only, with `DropDeduplicator` + `isPreparingOutgoingOffer` duplicate-initiation guards), `⌘C`/`⌘V` paste + context-menu `Paste` into the Wi-Fi pane (`didBecomeActiveNotification` clipboard sync for Finder copies), and a themed Wi-Fi drop zone supporting multi-file and recursive folder offers while keeping USB drag/drop/clipboard untouched.
     - Removed redundant top-level **Preview** toolbar button while keeping Spacebar Quick Look, **Preview** in right-click context menus for supported files, **Refresh**, and clean Wi-Fi/USB headers & waiting/outcome states (`Waiting`, `Declined`, `Timed Out`, `Disconnected`, `Cancelled`, live `MiB/s` + ETA, `TransferHistoryEntry` **Show in Finder**).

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
- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** — `22/22` tests across `3` suites (`1.062 s`), covering USB/MTP regression (`11/11`), W1 (`7/7`), and W2 (`4/4` pinned HTTPS streaming/SHA-256/collision/cancellation/security).
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** — `33/33` tests across `2` suites (`1.902 s`), including Prompt 15B (`wirelessDropClipboardAndIndependentIndicators`), Prompt 16 (`incomingOfferValidationAndImmediateActiveProgressTransition`), and stabilized `remoteThumbnailLoadingAndInvalidation` polling wait in `BrowserFeaturesTests.swift`.
- **Running Dev App:** `1.2.0-w2-dev` (`PID 83569`, compatible binary from `51f3b3f` preserved without unnecessary rebuild); `/Applications/DroidBridge.app` (`1.0.2`) and `~/Library/Application Support/DroidBridge/wifi_public_identity.json` preserved.
- **Prepared Phase 2 Fixture (`macOS/DroidBridgeApp/build/phase2_test_fixture/`):**
  - `empty_0byte.bin` (`0 B`): `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`
  - `sample_1.txt`: `9f561974eaf7efb6a8051bbdc81098cb19390ca8a2c04e59c268c258f6b80349`
  - `sample_2.txt`: `0b5fc08d582d6e209960061c2801bec1c4b81637ea7861fdf93bcb843a821803`
  - `NestedFolder/sub_note.txt`: `874e038d66355ffed95943cec0284d3e742d7d15f8e61557ee10c507a40c0948`

### Cross-Platform Hardware Status (Distinguished from Automated Tests)
- **Physical Phase 2 Confirmed PASS (`Infinix GT 20 Pro` `0.2.0`–`0.3.2` ↔ `1.2.0-w2-dev`):**
  - W1 pairing, trusted reconnect (`0` prompts on same binary), and revocation (`401`): **PASS**
  - Mac-to-Android (`2.1 MB` EMS) and Android-to-Mac wireless transfer: **PASS**
  - Incoming approval (`Accept & Save`), wireless drag-and-drop, and Android Gallery Share Menu → Mac: **PASS**
- **Remaining Physical Phase 2 Checks (Interactive Multi-Device Session Pending):** **NOT TESTED** — bidirectional fixture SHA-256 (`0`-byte + nested folder + `>4 GiB` file), clipboard (`⌘C`/`⌘V`), multi-file & Files-app Share Menu, Decline & duplicate `Keep Both` conflicts, mid-transfer cancel & Wi-Fi disconnect recovery, insufficient storage + `.part` cleanup, simultaneous independent USB+Wi-Fi green dots, USB regression with updated `IncomingWiFiOfferSheet`, offline LAN (no internet), and two-MacBook simultaneous W4 sessions (`MacBook Air` + `MacBook Pro`).

---

## 3. Blockers & Next Steps
- **Phase 2 Acceptance Gate:** Complete the single consolidated interactive Phase 2 / W4 hardware checklist against `1.2.0-w2-dev` (`PID 83569`) + Android `0.3.2` (`11e4710`) + second MacBook.
- **Phase 3 Readiness Blockers:**
  1. `origin/docs/phase3-protocol` (`6bef54a`) is not yet merged to `origin/main` (`9a1a93d`), and `Shared/` lacks Phase 3 test fixtures (also clarify whether `rename`/`delete` will be added to v1.1 beyond `list`/`stat`/`thumbnail`/`download`/`upload`/`mkdir`).
  2. Phase 2 W2/W3/W4 physical acceptance prerequisites in `Docs/PHASE_3_ROADMAP.md` remain open.
  3. Android counterpart (`0.3.2`, `11e4710`) has no Phase 3 remote-fs endpoints yet (`PUT /v1/fs/android/grants`, `GET /v1/fs/android/requests`, `POST /response`, `PUT /stream`).
