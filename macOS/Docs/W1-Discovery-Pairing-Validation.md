# DroidBridge macOS — W1: Wi-Fi Discovery & Secure Pairing Validation

- **Milestone:** W1 (Discovery & Secure Pairing)
- **Branch:** `dev/macos`
- **Protocol Baseline:** [`Docs/PROTOCOL.md`](../../Docs/PROTOCOL.md) v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`) & [`Shared/WIFI_V1_FIXTURES.json`](../../Shared/WIFI_V1_FIXTURES.json)
- **Android Cross-Platform Checkpoint (`origin/dev/android`):** Reviewed `Android/DEVELOPMENT_STATUS.md` (`f9190812aad51128dadd362068d90e1d6cdd9589` — Transfer UX complete, API 26 TLS 1.2 + API 29+ TLS 1.3 ready, awaiting physical W1 pairing interoperability with macOS server)
- **W1 Status:** **PARTIAL** (Local macOS server, Keychain ECDSA P-256 identity, TLS 1.3 & TLS 1.2 cipher profiles, SPKI pinning, DNS-SD `_droidbridge._tcp`, QR/manual pairing, single-use expiry/replay/rate-limit security, trust revocation, UI integration, and automated tests **PASS**; live physical Android–macOS cross-platform Wi-Fi pairing & mDNS discovery remain **NOT TESTED** interactively)

---

## 1. Implemented Architecture (`macOS/`)

Kept completely independent from USB/MTP (`DroidBridgeTransfer` / `CMTPBridge`) in a dedicated module **`DroidBridgeWiFi`** (`macOS/DroidBridgeCore/Sources/DroidBridgeWiFi/`) built with official Apache-2.0 Apple packages (`apple/swift-nio` `2.106.0` `NIOHTTP1`/`NIOCore`/`NIOEmbedded`, `apple/swift-certificates` `1.22.0` `X509`/`SwiftASN1`), `Network.framework`, `Security`, and `CryptoKit`:

1. **Protocol & Strict Validation (`WiFiProtocolModels.swift`):**
   - Enforces `v == 1`, UTF-8 `application/json`, `256 KiB` JSON limit (`413 LIMIT_EXCEEDED`), duplicate JSON key rejection, strict integer rejection of floats (`1.5`, `0.0`) on `v`/`port`/`sizeBytes`, UUID validation, 64-hex lowercase `spki` / `sha256` validation, 43-char unpadded base64url 32-byte tokens, relative path traversal rejection, and `Error` contract (`400`–`507`).
2. **Cryptographic & Keychain Identity (`WiFiCryptoAndKeychain.swift`):**
   - Generates & persists installation UUIDv4 (`macId`) and permanent Keychain ECDSA P-256 private key (`kSecAttrKeyTypeECSECPrimeRandom`, `256` bits, never exported) alongside a `swift-certificates` self-signed X.509 v3 leaf certificate (`digitalSignature`, `serverAuth`, `BasicConstraints.notCertificateAuthority`, SHA-256 ECDSA) bound via `SecIdentityCreateWithCertificate` and pinning digest `spki` (SHA-256 of DER `SubjectPublicKeyInfo`).
   - Supports certificate renewal reusing the same Keychain key so `spki` and trusted identity remain intact.
3. **DNS-SD / mDNS & TLS 1.2/1.3 HTTPS Server (`WiFiDiscoveryAndServer.swift`):**
   - Configures `NWProtocolTLS` with Keychain `SecIdentity`, min `TLSv12`, max `TLSv13`, no TLS session tickets / 0-RTT, approved suites (`0x1301`, `0x1302`, `0x1303` for TLS 1.3; `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256` / `TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384` for TLS 1.2).
   - Binds OS ephemeral port, advertises `_droidbridge._tcp.local.` with TXT `v=1`, `id=<macId>`, `name=<displayName>`, filters incoming peers to direct local IPv4/IPv6 network ranges (`LocalNetworkInspector`), and frames HTTP/1.1 cleanly via `NIOHTTP1` on dedicated single-thread `NIOFramingThread`.
   - Routes `POST /v1/pair`, Bearer-authenticated `GET /v1/info`, and Bearer-authenticated `DELETE /v1/pairing` (W2 transfer endpoints intentionally omitted and return `404` / `401`).
4. **Invitations, Rate Limiting & Trusted Device Persistence (`PairingCoordinator.swift`, `TrustedDeviceStore.swift`):**
   - Memory-only 32-byte single-use invitations generated strictly when Mac pairing UI is open (`120 s` TTL, atomically consumed, invalidated when pairing UI closes), bounded explicit user approval (`min(60 s, remaining TTL)`), sliding-window per-peer failure rate limiter (`429 RATE_LIMITED`), and Keychain-persisted SHA-256 token digests compared via constant-time `ConstantTime.equals` (`Revoke` deletes trust & credential immediately -> `401 UNAUTHORIZED`).
5. **Native macOS UI (`WiFiManager.swift`, `WiFiPairingSheet.swift`, `ContentView.swift`, `SettingsView.swift`, `build_app.sh`):**
   - Added toolbar `Wi-Fi Pair` button, scannable CoreImage QR code (`CIQRCodeGenerator`) with live countdown, collapsed `Manual Pairing Fallback` endpoint/JSON copy disclosure, explicit `Confirm Pairing Request` card (`Decline` / sage-green `Allow Pairing`), Trusted Phones list with `Revoke`, Wi-Fi service enable toggle in Settings, and `NSBonjourServices` (`_droidbridge._tcp`) + `NSLocalNetworkUsageDescription` in `Info.plist`.

---

## 2. Automated Verification vs Cross-Platform Hardware Status

### Local Automated Tests (`swift test`, Isolated Loopback / Scoped Keychain)
- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** — `16/16` tests across `2` suites (`1.052 s`):
  - `DroidBridgeTransfer Unit Tests` (USB regression): `11/11` **PASS** (`0.009 s`).
  - `DroidBridgeWiFi W1 Protocol, Security & Pairing Tests`: `5/5` **PASS** (`1.051 s`):
    - `WIFI_V1_FIXTURES.json` vectors (`emptyBytes`, `utf8Abc`), `>4 GiB` (`4294967297`), invalid sizes (`-1`, `-4294967297`, `1.5`, `0.0`), path traversal rejection, duplicate JSON keys, float version rejection, and error codes (`400`–`507`).
    - Real macOS Keychain UUIDv4 + permanent ECDSA P-256 `SecKey` + `Certificate` renewal preserving `spki` + Keychain SHA-256 trust digest persistence & revocation.
    - DNS-SD TXT parsing with duplicate Mac display names (`id` disambiguation) and local vs public IP enforcement.
    - `120 s` invite expiry (`410`), declined approval (`403`), single-use replay rejection (`410`), approval timeout (`410`), and rate limiting (`429`).
    - Live loopback HTTPS (`NWListener` + pinned `NWConnection`): wrong SPKI rejection, TLS 1.1 rejection (`-9836`), unauthenticated `401`, TLS 1.2 `ECDHE_ECDSA_WITH_AES_128_GCM_SHA256` `POST /v1/pair` (`201`), TLS 1.3 authenticated `GET /v1/info` (`200`), replay `410`, `DELETE /v1/pairing` (`200`), and post-revocation `GET /v1/info` (`401`).
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** — `28/28` tests across `2` suites (`1.099 s`), including new `W1 WiFiManager` lifecycle, QR payload/image generation, window close invite invalidation, and trust revocation test (`0.317 s`).
- **Debug App Bundle (`./macOS/DroidBridgeApp/build_app.sh`):** **PASS** — `DroidBridge.app` compiled, `Info.plist` `NSBonjourServices` / `NSLocalNetworkUsageDescription` verified, `codesign --verify --deep --strict` valid.

### Cross-Platform & Interactive Results (Distinguished from Automated Tests)
- **Live Android Phone ↔ macOS W1 Pairing & mDNS Discovery (`Infinix GT 20 Pro` + Android W1 client):** **NOT TESTED** — awaits Android W1/QR pairing build on physical phone over shared local Wi-Fi network.
- **Installed `1.0.2` Release USB Interactive Spot-Check & Clean-Mac Verification:** Remains **NOT TESTED**.

---

## 3. Blockers & Next Steps
- **Blockers:** None in macOS code; physical Android–macOS W1 pairing requires an interactive physical phone test session running Android's matching v1.0 QR/DNS-SD client.
- **Next Authorized Steps:** Physical Android–macOS W1 interoperability verification on local Wi-Fi, followed by W2 transfer endpoints once authorized.
