# DroidBridge — Android Development Status

- **Current Milestone:** Physical Scoped-IPv6 Pairing Regression Fix (`0.4.5`, `versionCode = 18` — **Installed on `Infinix X6871` (`1487 ms` cold start); Ready for Physical QR Pairing & R4/W4 Retest**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`) + `Docs/PHASE_3_PROTOCOL.md` v1.1 (`f8e846b`, PR #2 `OPEN` into `main`)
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

## Scoped-IPv6 Pairing Regression Fix (`0.4.5`)

- **Root Cause (`PeerEndpointResolver.kt`):** In `v0.4.4` (`c15e43e`), `ScopedLocalSocketFactory.createSocket()` bypassed `ScopedSocket` whenever `onConnectAttempt == null` (all production calls). Because OkHttp 4.12.0 strips IPv6 scope IDs in `HttpUrl` and bypasses custom `Dns.lookup` for literal IPv6 addresses, scoped link-local IPv6 connections (`fe80::...%wlan0`) lost their `scopeId` at `Socket.connect` on physical devices.
- **Fix & Regression Test (`PeerEndpointResolver.kt`, `W1TlsAndApiSecurityTest.kt`):** Updated `ScopedLocalSocketFactory.createSocket()` to return unwrapped `delegate.createSocket()` only when `onConnectAttempt == null && !expectedHost.contains(':')` (preserving API 26–29 Conscrypt compatibility for IPv4/loopback), while keeping `ScopedSocket` active for all IPv6 hosts (`expectedHost.contains(':')`). Added `scopedLocalSocketFactory_wrapsIpv6EvenWithoutCallbackAndUnwrapsIpv4`.

## Automated & Device Verification (`0.4.5`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`48` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - `droidbridge_w1_diag.log` from `20:03` confirmed `v0.4.4` failed `pair pre-request` with `ConnectException: Failed to connect to /[fe80::1473:ded3:a5cd:74ef]:64455` (missing `%wlan0` scope ID).
  - `0.4.5` (`versionCode = 18`) installed in place via `adb install -r` -> `Success`, preserving app data, SAF grants, preferences, and transfer history.
  - Cold-start (`am start -S -W`): `1487 ms` (`WaitTime: 1490 ms`).
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.5.apk` (`41M`, SHA-256 `1ff4dcb9fc44c34b8740ad2aca4e4a19aaf32dc4d07814ae80e7549b05c63399`, `versionCode = 18`, `versionName = "0.4.5"`, `minSdk = 26`, `targetSdk = 36`, debug-signed)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.4.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`

## Remaining Blockers

- **Interactive QR Scan & Physical R4/W4 Retest:** The user unpaired the previous peer at `20:03:20`; interactive QR scan on `Infinix X6871` against the running MacBook Air server (`1.3.0-phase3-dev`), Mac approval, reconnection, and physical R4/W4 acceptance remain pending interactive execution.
- **PR #2 Merge & Phase 4:** `PR #2` (`f8e846b`) remains `OPEN` into `main`; Phase 4 specification is not yet published in `Docs/`.
