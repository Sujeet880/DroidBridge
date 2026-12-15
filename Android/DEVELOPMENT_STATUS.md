# DroidBridge — Android Development Status

- **Current Milestone:** W1 Socket-Boundary IPv6 Scope Fix & Diagnostic Hardening (`0.1.5`, `versionCode = 6` — **Awaiting Physical W1 Acceptance**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`

## W1 Definitive Interoperability Fix (`0.1.5`)

- **Socket-Boundary IPv6 Scope Preservation (`ScopedLocalSocketFactory`, `PeerPinnedTls`):** Confirmed that OkHttp 4.12.0 bypasses custom `Dns.lookup` for literal IPv6 hosts (`canParseAsIpAddress()`), stripping `%wlan0` and passing an unscoped `Inet6Address` (`scopeId = 0`) to `Socket.connect`. Implemented `ScopedLocalSocketFactory` wrapping `Network.socketFactory` (preserving per-client Wi-Fi `Network` binding without global process binding) to restore the resolved `Inet6Address` interface scope at `Socket.connect`.
- **Sanitized Persistent Diagnostic Log (`W1DiagnosticLog`):** Bounded (`40`-entry) app-private log (`droidbridge_w1_diag.log`) surviving USB disconnection without recording secrets.

## Automated & Emulator Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (36/36 unit tests passed, 0 failed, 0 skipped; 0 lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (16/16 instrumentation tests passed).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - `0.1.5` installed in place (`adb install -r`).
  - Physical QR pairing & authenticated `/v1/info` on `0.1.5`: **PENDING** physical hardware acceptance test.

## Remaining Blockers

- Physical Android–macOS W1 QR pairing, authenticated `/v1/info`, disconnect, and reconnect acceptance on `0.1.5` remain pending.
- Live W2 endpoints and public Share Menu manifest registration remain gated on W1 physical acceptance.
