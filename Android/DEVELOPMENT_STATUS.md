# DroidBridge — Android Development Status

- **Current Milestone:** W1 Networking Hardening & Minimal Home UX (`0.1.4`, `versionCode = 5` — **Awaiting Physical W1 Acceptance**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`

## W1 Networking & UX Fixes (`0.1.4`)

- **Peer-Scoped Endpoint Resolver (`PeerEndpointResolver`):** Matches DNS-SD endpoints strictly by `macId` (never display name), prioritizes directly connected local IPv4 subnets then local IPv4/IPv6 ULA/scoped IPv6 link-local (`MAX_CANDIDATES = 4`), preserves/attaches `NetworkInterface` scope for IPv6 link-local sockets, and binds per-client `OkHttpClient.socketFactory` to the active Wi-Fi `Network` without globally binding the process.
- **HTTP/1.1 & Pre/Post-Request Safety (`PeerPinnedTls`, `DroidBridgeApiClient`):** Explicitly enforces `Protocol.HTTP_1_1` only, separates `PreRequestNetworkFailure` / `EndpointFailure` (safe pre-request fallback) from `PostRequestNetworkFailure` (via `EventListener`, never replaying `POST /v1/pair` after transmission), separates `TlsFailure` and `CertificateMismatch`, logs sanitized diagnostics only, and keeps raw network diagnostics out of user-facing UI.
- **Minimal Home & Reconnection (`HomeScreen`, `WifiDeviceRepository`, `DroidBridgeNavGraph`):** App-lifecycle-scoped discovery (`ON_START`/`ON_STOP`), compact `Available nearby` cards directly below the connection card, concise `Connected` / `Disconnected` / `Available nearby` states, and bounded automatic reconnection on startup/discovery/network changes.

## Automated & Emulator Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (35/35 unit tests passed, 0 failed, 0 skipped; 0 lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (16/16 instrumentation tests passed).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - Minimal Home UI & live DNS-SD discovery (`Pritam’s MacBook Air`, `Available nearby`): **PASS** (verified on `0.1.1`/`0.1.3`).
  - Physical QR pairing & authenticated `/v1/info` on `0.1.4`: **PENDING** physical hardware acceptance test.

## Remaining Blockers

- Physical Android–macOS W1 QR pairing, authenticated `/v1/info`, disconnect, and reconnect acceptance on `0.1.4` remain pending.
- Live W2 endpoints and public Share Menu manifest registration remain gated on W1 physical acceptance.
