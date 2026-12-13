# DroidBridge — Android Development Status

- **Current Milestone:** W1 Compatibility & Security Verification (**Android Verified Across API 26, 29, 37 — Physical Interoperability Pending**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **W1 Feature Commit:** `7249b15e8fbe313eb27251fa384ebf55778d3517`
- **W1 Stabilization & UI Commits:** `20162e3`, `2f45816`

## Compatibility & TLS Verification Results

- **Unit Tests & Lint (`./gradlew assembleDebug testDebugUnitTest lintDebug`):** **PASSED** (20/20 unit & security tests passed, 0 lint errors).
- **API 26 (`DroidBridge_API26` — Android 8.0, `arm64-v8a`):** **PASSED** (`connectedDebugAndroidTest`). Negotiated `TLSv1.2` / `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256`; rejected `TLSv1.1`, wrong SPKI, expired cert, missing `serverAuth`, changed key, and redirects; accepted same-key renewal; Keystore AES-GCM & NSD lifecycle passed.
- **API 29 (`DroidBridge_API29` — Android 10.0, `arm64-v8a`):** **PASSED** (`connectedDebugAndroidTest` + app launch). Negotiated `TLSv1.3` / `TLS_AES_128_GCM_SHA256`; rejected `TLSv1.2`-only server, wrong SPKI, expired cert, missing `serverAuth`, changed key, and redirects; Keystore AES-GCM & NSD lifecycle passed.
- **API 37 (`Medium_Phone_API_37.0` — Android 17.0, `arm64-v8a`):** **PASSED** (`connectedDebugAndroidTest` + 2.0x font scale + landscape layout). Negotiated `TLSv1.3` / `TLS_AES_128_GCM_SHA256`.
- **Defects Fixed:** None required during this compatibility pass.

## Current macOS W1 Availability & Remaining Physical Gates

- **macOS W1 Server:** **NOT STARTED** per `origin/dev/macos:macOS/DEVELOPMENT_STATUS.md` (macOS team is focused on USB/MTP).
- **Remaining Physical Tests:** Final production UI check on physical phone, actual camera QR scanning, real local Wi-Fi/mDNS discovery, and the 15-point physical Android–macOS W1 interoperability & security suite.

## Unresolved Shared Protocol Issues

1. Initial manual pairing trust-data acquisition for *unpaired* Macs without QR scanning.
2. `DELETE /v1/pairing` response schema and offline revocation expectations.
3. Recovery after a successful `POST /v1/pair` response is lost.

## Recommended Next Task

- Keep the physical Android phone disconnected until the macOS W1 server is ready on `origin/dev/macos`, then run the combined physical UI + 15-point W1 interoperability acceptance session.
