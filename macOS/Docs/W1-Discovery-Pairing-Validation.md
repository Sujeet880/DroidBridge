# DroidBridge macOS — W1: Wi-Fi Discovery & Secure Pairing Validation

- **Milestone:** W1 (Discovery & Secure Pairing)
- **Branch:** `dev/macos`
- **Protocol Baseline:** [`Docs/PROTOCOL.md`](../../Docs/PROTOCOL.md) v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`) & [`Shared/WIFI_V1_FIXTURES.json`](../../Shared/WIFI_V1_FIXTURES.json)
- **Android Cross-Platform Checkpoint (`origin/dev/android`):** Reviewed `Android/DEVELOPMENT_STATUS.md` (`acc41a018eadf4a2e0375204874a1129bb585de0` — `0.1.5` socket-boundary IPv6 scope fix + `NsdDiscoveryManager.onAvailable` Wi-Fi recovery; awaiting physical phone restart/reconnect acceptance)
- **W1 Status:** **PARTIAL** (Local macOS server, Keychain ECDSA P-256 identity, TLS 1.3 & TLS 1.2 cipher profiles, SPKI pinning, DNS-SD `_droidbridge._tcp`, upgraded `320/480 pt` QR pairing UI, Keychain prompt reduction, `NWPathMonitor` Bonjour refresh, `18/18` Core + `28/28` App automated tests, AND initial physical Android–macOS QR pairing / approval / revocation / re-pairing **PASS**; live physical-phone trusted reconnect across updated dev-app restart & network drop awaits post-Prompt-14C physical confirmation after one-time ad-hoc `cdhash` Keychain approval)

---

## 1. Implemented Architecture (`macOS/`)

Kept completely independent from USB/MTP (`DroidBridgeTransfer` / `CMTPBridge`) in a dedicated module **`DroidBridgeWiFi`** (`macOS/DroidBridgeCore/Sources/DroidBridgeWiFi/`) built with official Apache-2.0 Apple packages (`apple/swift-nio` `2.106.0` `NIOHTTP1`/`NIOCore`/`NIOEmbedded`, `apple/swift-certificates` `1.22.0` `X509`/`SwiftASN1`), `Network.framework`, `Security`, and `CryptoKit`:

1. **Protocol & Strict Validation (`WiFiProtocolModels.swift`):**
   - Enforces `v == 1`, UTF-8 `application/json`, `256 KiB` JSON limit (`413 LIMIT_EXCEEDED`), duplicate JSON key rejection, strict integer rejection of floats (`1.5`, `0.0`) on `v`/`port`/`sizeBytes`, UUID validation, 64-hex lowercase `spki` / `sha256` validation, 43-char unpadded base64url 32-byte tokens, relative path traversal rejection, and `Error` contract (`400`–`507`).
2. **Cryptographic & Keychain Identity (`WiFiCryptoAndKeychain.swift`):**
   - Generates & persists installation UUIDv4 (`macId`) and permanent Keychain ECDSA P-256 private key (`kSecAttrKeyTypeECSECPrimeRandom`, `256` bits, never exported) alongside a `swift-certificates` self-signed X.509 v3 leaf certificate (`digitalSignature`, `serverAuth`, `BasicConstraints.notCertificateAuthority`, SHA-256 ECDSA) bound via `SecIdentityCreateWithCertificate` and pinning digest `spki` (SHA-256 of full ASN.1 DER `SubjectPublicKeyInfo` via `P256.Signing.PublicKey(x963Representation:).derRepresentation`), with explicit `SecIdentityCopyCertificate` leaf/SPKI revalidation (`8574f58`).
   - Supports certificate renewal reusing the same Keychain key so `spki` and trusted identity remain intact.
   - **Prompt 14C Keychain Prompt Reduction & Root Cause:** Non-secret public metadata (`macId` + leaf `certificateDER`) migrates seamlessly into `~/Library/Application Support/DroidBridge/wifi_public_identity.json` (`0600`) without rotating the Keychain key or SPKI; `TrustedDeviceStore.authenticate()` keeps `lastSeenAt` in memory without calling `SecItemUpdate` on every `/v1/info` reconnect poll; and process-wide `keychainLock` serializes `Security` API operations. Remaining rebuild-time Login Keychain prompts during local development stem from ad-hoc signing (`Signature=adhoc`, `TeamIdentifier=not set`, designated requirement pinned to per-build Mach-O `cdhash`), whereas same-binary restarts and trusted reconnects require zero extra prompts once approved (and production Apple Developer / Developer ID signing eliminates per-build ACL invalidation).
3. **DNS-SD / mDNS & TLS 1.2/1.3 HTTPS Server (`WiFiDiscoveryAndServer.swift`):**
   - Configures `NWProtocolTLS` with Keychain `SecIdentity`, min `TLSv12`, max `TLSv13`, no TLS session tickets / 0-RTT, approved suites (`0x1301`, `0x1302`, `0x1303` for TLS 1.3; `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256` / `TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384` for TLS 1.2).
   - Binds OS ephemeral port, advertises `_droidbridge._tcp.local.` with TXT `v=1`, `id=<macId>`, `name=<displayName>`, monitors local IP changes via `NWPathMonitor` to refresh Bonjour advertisement on network transitions, filters incoming peers to direct local IPv4/IPv6 network ranges (`LocalNetworkInspector`), and frames HTTP/1.1 cleanly via `NIOHTTP1` on dedicated single-thread `NIOFramingThread`.
   - Routes `POST /v1/pair`, Bearer-authenticated `GET /v1/info`, and Bearer-authenticated `DELETE /v1/pairing` (W2 transfer endpoints intentionally omitted and return `404` / `401`).
4. **Invitations, Rate Limiting & Trusted Device Persistence (`PairingCoordinator.swift`, `TrustedDeviceStore.swift`):**
   - Memory-only 32-byte single-use invitations generated strictly when Mac pairing UI is open (`120 s` TTL, atomically consumed, invalidated when pairing UI closes), bounded explicit user approval (`min(60 s, remaining TTL)`), sliding-window per-peer failure rate limiter (`429 RATE_LIMITED`), and Keychain-persisted SHA-256 token digests compared via constant-time `ConstantTime.equals` (`Revoke` deletes trust & credential immediately -> `401 UNAUTHORIZED`).
5. **Native macOS UI (`WiFiManager.swift`, `WiFiPairingSheet.swift`, `ContentView.swift`, `SettingsView.swift`, `build_app.sh`):**
   - Added toolbar `Wi-Fi Pair` action, high-contrast `320×320 pt` CoreImage QR code (`520 px` nearest-neighbor `.interpolation(.none)` with white quiet zone) + **Expand QR** toggle (`480×480 pt`), live expiry countdown + **Generate New Code**, collapsed **Manual Connection Details** (`host:port` + **Copy Pairing Code** fallback), explicit `Confirm Pairing Request` card (`Decline` / sage-green `Allow Pairing`), Trusted Phones list with `Revoke`, Wi-Fi service enable toggle in Settings, clean Bonjour/server teardown on `NSApplication.willTerminateNotification`, removal of technical `_droidbridge._tcp` discovery debug clutter from ordinary pairing UI, and `NSBonjourServices` (`_droidbridge._tcp`) + `NSLocalNetworkUsageDescription` in `Info.plist`.

---

## 2. Automated Verification vs Cross-Platform Hardware Status

### Local Automated Tests (`swift test`, Isolated Loopback / Scoped Keychain)
- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** — `18/18` tests across `2` suites (`1.059 s`):
  - `DroidBridgeTransfer Unit Tests` (USB regression): `11/11` **PASS** (`0.010 s`).
  - `DroidBridgeWiFi W1 Protocol, Security & Pairing Tests`: `7/7` **PASS** (`1.058 s`):
    - `WIFI_V1_FIXTURES.json` vectors (`emptyBytes`, `utf8Abc`), `>4 GiB` (`4294967297`), invalid sizes (`-1`, `-4294967297`, `1.5`, `0.0`), path traversal rejection, duplicate JSON keys, float version rejection, and error codes (`400`–`507`).
    - Real macOS Keychain UUIDv4 + permanent ECDSA P-256 `SecKey` + `Certificate` renewal preserving `spki` + Keychain SHA-256 trust digest persistence & revocation.
    - Public identity metadata cache migration preserving `macId`/`spki` and leaf `certificateDER` without rotating Keychain private keys (`publicIdentityMetadataCachePreservesKeys`).
    - DNS-SD TXT parsing with duplicate Mac display names (`id` disambiguation) and local vs public IP enforcement.
    - `120 s` invite expiry (`410`), declined approval (`403`), single-use replay rejection (`410`), approval timeout (`410`), and rate limiting (`429`).
    - Live loopback HTTPS (`NWListener` + pinned `NWConnection`): wrong SPKI rejection, TLS 1.1 rejection (`-9836`), unauthenticated `401`, TLS 1.2 `ECDHE_ECDSA_WITH_AES_128_GCM_SHA256` `POST /v1/pair` (`201`), TLS 1.3 authenticated `GET /v1/info` (`200`), replay `410`, `DELETE /v1/pairing` (`200`), and post-revocation `GET /v1/info` (`401`).
    - Trusted reconnect across full server restart + changed ephemeral port (`port2 != port1`) using existing valid bearer credential with **0** Keychain writes during `/v1/info` authentication, followed by post-revocation `401 UNAUTHORIZED` (`trustedReconnectAcrossRestartAndPortChangeWithoutKeychainWrite`).
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** — `28/28` tests across `2` suites (`45.646 s`), including `W1 WiFiManager` lifecycle, QR payload/image generation, window close invite invalidation, and trust revocation.
- **Debug App Bundle (`./macOS/DroidBridgeApp/build_app.sh`):** **PASS** — `macOS/DroidBridgeApp/build/DroidBridge.app` built (`arm64`), ad-hoc signed, `codesign --verify --deep --strict` valid, and launched (`PID 60151`, preserving installed `/Applications/DroidBridge.app` `1.0.2`). Note: rebuilt ad-hoc `cdhash` triggered `SecurityAgent` (`PID 60155`) awaiting one-time user Keychain **Always Allow**.

### Cross-Platform & Interactive Results (Distinguished from Automated Tests)
- **Live Android–macOS W1 Pairing & Revocation (`Infinix GT 20 Pro`, user acceptance on `8574f58`):**
  - QR code pairing: **PASS**
  - Explicit Mac pairing approval: **PASS**
  - Secure connected status: **PASS**
  - Trusted-device revocation: **PASS**
  - `Pairing Required` status after revocation: **PASS**
  - Successful re-pairing: **PASS**
- **Live Physical-Phone Restart / Network-Drop Trusted Reconnect & Updated `320/480 pt` QR Sheet (Prompt 14C dev build `PID 60151`):** **NOT TESTED** — dev app awaits user's one-time SecurityAgent Keychain **Always Allow** and interactive reconnect check with `Infinix GT 20 Pro`.
- **Installed `1.0.2` Release USB Interactive Spot-Check & Clean-Mac Verification:** Remains **NOT TESTED**.

---

## 3. Blockers & Next Steps
- **Limitations / Coordination:** Ad-hoc dev rebuilds change binary `cdhash`, causing one-time SecurityAgent Keychain ACL prompts per rebuild (resolved automatically by Apple Developer / Developer ID signing in production; same-binary restarts and reconnects prompt 0 times once allowed). Cross-platform note on `origin/dev/android` (`acc41a0`): ensure `startDiscovery()` re-runs when opening/returning to the Mac device list if NSD discovery was stopped before macOS changed ephemeral ports.
- **Next Authorized Steps:** Click **Always Allow** on SecurityAgent for `DroidBridge.app`, run the short physical phone restart + Wi-Fi drop trusted reconnect verification on `Infinix GT 20 Pro` + updated `320/480 pt` QR UI check, and proceed to W2 transfer endpoints only after Master Control sign-off.
