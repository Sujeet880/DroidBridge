# DroidBridge — Android Development Status

- **Current Milestone:** Phase 3 API 26/29/37 Compatibility & Cross-Platform Contract Verification (`0.4.4`, `versionCode = 17` — **17/17 Instrumentation Tests Passing on API 26, 29, and 37; Installed on Physical Phone**)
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

## API 26/29 Conscrypt Fix & Contract Verification (`0.4.4`)

- **API 26–29 Conscrypt `SocketImpl` Fix (`PeerEndpointResolver.kt`):** On Android API 26–29, Conscrypt's `SSLSocketFactory.createSocket(Socket, ...)` inspects the raw `Socket`'s `FileDescriptor` directly, which failed with `SocketException("Socket is closed")` when `ScopedLocalSocketFactory.createSocket()` wrapped `delegate.createSocket()` in `ScopedSocket`. Updated `ScopedLocalSocketFactory.createSocket()` to return `delegate.createSocket()` directly when `onConnectAttempt == null` (while `.dns(...)` and `createSocket(host/addr, port)` continue preserving scoped IPv6 `Inet6Address`), resolving all 3 API 26/29 TLS instrumentation failures.
- **macOS Phase 3 Contract Alignment (`origin/dev/macos` `0ffc6e0`):** Verified 1-to-1 route, parameter, header, and error-code alignment between Android `0.4.4` and macOS `1.3.0-phase3-dev` (`0ffc6e0`, `59/59` macOS tests passing) across `/v1/fs/mac/*` and `/v1/fs/android/*`.
- **Production Mutation Gate:** `RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED = false` remains enforced in both engine and UI until PR #2 merges to `main` and physical R4 macOS interoperability is verified.

## Automated & Physical Verification (`0.4.4`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`47` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):**
  - `0.4.4` (`versionCode = 17`) installed in place (`adb install -r` -> `Success`), preserving app data, paired MacBook, SAF permissions, and transfer history.
  - Cold-start (`am start -S -W`): `1795 ms` (initial post-install) / `1209 ms` (steady cold launch).
- **Exported & Retained Desktop APKs:**
  - Latest: `~/Desktop/DroidBridge-Phase3-Test-v0.4.4.apk` (`41M`, SHA-256 `f34376a55cc5fa76ccfcae5b017f8aa05f8943e6b3dd746573b5d57233f02e37`)
  - Previous: `~/Desktop/DroidBridge-Phase3-Test-v0.4.3.apk`
  - Pre-Phase-3 Reference: `~/Desktop/DroidBridge-W3-Test-v0.3.2.apk`
- **User-Confirmed Physical Baseline (`0.3.0`–`0.3.2`):** W1 pairing/reconnect, bidirectional W2 transfers, macOS drag-and-drop, and Gallery Share Menu.

## Remaining Blockers

- **PR #2 Merge & Physical R4 / W4 Interoperability:** `PR #2` (`f8e846b`) remains `OPEN` awaiting merge to `main`. Interactive physical R4 (`Browse Mac`, `Mac -> Android` relay, controlled mutation verification) against `macOS 1.3.0-phase3-dev` and simultaneous W4 two-MacBook runs remain pending physical multi-device execution.
- **Phase 4 Background Receiving:** No approved Phase 4 specification is published in `Docs/`; Android-only `ReceivingLifecycleReadiness` helper is prepared without active background services.
