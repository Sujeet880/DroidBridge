# DroidBridge — Android Development Status

- **Current Milestone:** W1 — Discovery and Secure Pairing (**Android Implementation Complete — Physical Interoperability Pending**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **M2-C Checkpoint:** `95cbf300617fe586f684d3619e83491809c03c31`

## Implemented W1 Features

- **Persistent Installation Identity (`InstallationIdentityStore`):** Cryptographically random UUIDv4 stored in app-private `filesDir` and excluded from Android backups.
- **Native DNS-SD Discovery (`NsdDiscoveryManager` + `TxtRecordValidator`):** `_droidbridge._tcp` discovery using `ServiceInfoCallback` (API 34+) and `resolveService()` (API 26–33), validating `v=1`, `id=<UUID>`, `name`, and local IPv4/IPv6 (preserving link-local scope).
- **Peer-Pinned HTTPS/TLS (`PeerPinnedTls` + `DroidBridgeApiClient`):** OkHttp 4.12.0 peer-scoped clients enforcing TLS 1.3 only (API 29+) and TLS 1.2 `ECDHE_ECDSA` + `AES-GCM` (API 26–28), verifying ECDSA P-256, `digitalSignature` + `serverAuth`, validity dates, self-signature, and exact DER SPKI SHA-256 pin; redirects, proxies, cleartext HTTP, and connection-failure retries disabled.
- **Strict Protocol v1.0 JSON (`ProtocolJsonParser`):** 256 KiB cap, duplicate JSON key rejection, UUID/SPKI/token/port/local-IP validation.
- **Encrypted Trust Store (`TrustedPeerStore` + `AndroidKeystoreTrustCipher`):** AES-256-GCM Android Keystore-backed persistence with backup exclusions and explicit corruption handling.
- **QR Pairing & Management (`QrPairingScreen`, `WifiDeviceRepository`, `DevicesScreen`):** CameraX + bundled offline ML Kit QR scanner, `POST /v1/pair` (65s timeout for Mac approval), `GET /v1/info` verification, `DELETE /v1/pairing` revocation + local removal, and manual local endpoint fallback for already-trusted Macs.

## Automated & Emulator Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (20/20 unit & security tests passed, 0 lint errors).
- `./gradlew connectedDebugAndroidTest` (`emulator-5554`, API 37): **PASSED** (`AndroidKeystoreTrustTest` verified real Android Keystore AES-GCM encryption/persistence).

## Pending Interoperability Checks

- Physical Android-to-macOS W1 interoperability testing is **PENDING** (no `macOS/DEVELOPMENT_STATUS.md` or W1 macOS server available yet on `origin/dev/macos`).
- API 26–28 TLS 1.2 emulator/device verification is **PENDING** (only API 37 emulator was attached locally).

## Shared Protocol Ambiguities

1. **Initial Manual Pairing Trust Data:** Manual IP/port entry works for already-trusted Macs (reusing stored SPKI & bearer token), but how a user supplies initial SPKI + invite for an *unpaired* Mac without QR scanning is not specified in Protocol v1.0 (deferred to QR-only for new devices).
2. **Offline `DELETE /v1/pairing` & Lost `POST /v1/pair` Response:** `DELETE /v1/pairing` response schema is unspecified (treated as 2xx = confirmed remote revocation; unreachable = local removal with user notice). Lost `POST /v1/pair` responses have no recovery endpoint and require re-pairing.

## Recommended Next Task

- Synchronize with macOS W1 server once `origin/dev/macos` publishes W1 readiness, run the 15-point physical Wi-Fi interoperability checklist, and test TLS 1.2 on an API 26–28 emulator/device.
