# DroidBridge — M2-B: Phase 2 Technical Readiness and Architecture Audit

- **Audit Date:** 2026-12-13
- **Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd` (`1a35680`)
- **Application ID / Version:** `com.droidbridge.android` • `0.1.0` (`versionCode = 1`)
- **SDK Baseline:** `minSdk = 26`, `compileSdk = 36`, `targetSdk = 36`
- **Overall Verdict:** **READY WITH CONDITIONS** (Android foundation is clean and ready for incremental Phase 2 wiring; live networking remains **BLOCKED** pending Master Control approval of `Docs/PROTOCOL.md` v1.0 and TLS 1.3 / client-server role decisions).

---

## 1. Executive Summary

The accepted Android Phase 1 foundation (`0.1.0`) is structurally sound for Phase 2 integration without a rewrite or multi-module split. Its single-module Compose + `ViewModel` + `StateFlow` + `AppContainer` architecture can adopt real discovery, pairing, and transport behind small repository interfaces with minimal UI disruption.

**Five Critical Findings:**
1. **TLS 1.3 on API 26–28:** Stock Android only guarantees native TLS 1.3 starting on Android 10 (API 29). Retaining `minSdk = 26` with a strict TLS 1.3-only requirement requires bundling **Conscrypt** (`org.conscrypt:conscrypt-android`, Apache 2.0) or allowing TLS 1.2 fallback on API 26–28 (Master Control decision required).
2. **`NsdManager` API Evolution & Local Network Permissions:** `NsdManager.resolveService()` was deprecated in API 34 in favor of `registerServiceInfoCallback()` (`ServiceInfoCallback`). Android 16 (API 36) introduces opt-in `RESTRICT_LOCAL_NETWORK` testing, and Android 17+ (API 37+) enforces `ACCESS_LOCAL_NETWORK` at runtime.
3. **Deprecated `security-crypto`:** `androidx.security:security-crypto` (`EncryptedSharedPreferences`) is officially deprecated. Paired MacBook trust records and pairing metadata should use **Jetpack DataStore + Google Tink (`datastore-tink`)** backed by **Android Keystore**, while non-exportable device private keys live directly in Android Keystore.
4. **Offline QR Scanning:** Bundled **ML Kit Barcode Scanning** (`com.google.mlkit:barcode-scanning`) + **CameraX** works 100% offline on first launch with zero Google Play Services dependency (~2.4 MB APK impact), unlike the Play Services unbundled variant.
5. **Background Receiving Limits (API 34–36):** Android 14–16 strictly cap `dataSync` foreground services (~6 hours / 24 hours on API 35+) and block background/boot FGS starts. Always-on silent background receiving after force-stop or under OEM (e.g., Infinix) battery savers is **not** guaranteed; Phase 4 background receiving should use an explicit user-enabled receiving mode / foreground service or User-Initiated Data Transfer (UIDT) jobs.

---

## 2. Accepted Phase 1 Checkpoint Verification

- **Status:** **READY** (Verified)
- `Android/app/build.gradle.kts`: `applicationId = "com.droidbridge.android"`, `minSdk = 26`, `compileSdk = 36`, `targetSdk = 36`, `versionCode = 1`, `versionName = "0.1.0"`, external release-signing hooks intact.
- `Android/gradle/libs.versions.toml`: AGP `9.5.3`, Kotlin Compose `2.2.10`, Compose BOM `2025.05.00`, Navigation Compose `2.9.0`, Lifecycle `2.9.0`, Activity Compose `1.10.1`, Core KTX `1.16.0`.
- `AndroidManifest.xml`: Zero network, camera, nearby-device, or broad storage permissions.
- Physical-device QA (`Infinix X6871`, Android 16 / SDK 36) completed and accepted at `1a35680`.

---

## 3. Current Git and Workspace Status

- **Status:** **READY** (Verified)
- **Active Branch:** `dev/android` tracking `origin/dev/android` (`git@github.com:Sujeet880/DroidBridge.git`)
- **HEAD & Remote SHA:** `1a3568037e7644ec2d44624881ec73962f1dafdd` (synchronized; `1a35680` is an ancestor of `HEAD`).
- **Working Tree:** Clean prior to adding this report; no source, manifest, Gradle, shared, or macOS files modified.

---

## 4. Existing Android Architecture Readiness

- **Status:** **READY**
- **Current Wiring:** `DroidBridgeApplication` instantiates `AppContainer`, which holds concrete `MockDeviceRepository`, `MockTransferRepository`, and `SettingsRepository`. `DroidBridgeViewModelFactory` injects those concrete classes into `HomeViewModel`, `DevicesViewModel`, `SendFilesViewModel`, `BrowseMacViewModel`, `HistoryViewModel`, and `SettingsViewModel`.
- **State Propagation:** `StateFlow` updates propagate cleanly from `MockDeviceRepository.selectedDevice` (`combine` of `devices` and `selectedDeviceId`) to Home, Send Files, and Browse Mac. `MockTransferRepository` exposes `activeTransfer` and `history` `StateFlow`s.
- **UI Coupling:** UI screens (`HomeScreen`, `DevicesScreen`, `SendFilesScreen`, `BrowseMacScreen`, `HistoryScreen`, `SettingsScreen`) consume immutable UI state classes (`HomeUiState`, `DevicesUiState`, etc.). Only mock-only triggers (`Status` cycle button, `Clear`/`Restore Sample Devices`, `Show Mock Transfer`, `Clear`/`Restore Sample History`) are exposed on screens and should be gated behind `BuildConfig.DEBUG` or a `MockMode` flag once real repositories are wired.
- **Models & Unit Tests:** `DroidBridgeModels.kt` is already strictly UI-scoped (separate from protocol schemas). `DroidBridgeUnitTest.kt` directly instantiates `MockDeviceRepository` and `MockTransferRepository`, so preserving mocks as test fixtures keeps existing tests valid.

---

## 5. Minimal Future Integration Points

| Area | Current Implementation | Identified Limitation | Proposed Integration Point | Affected Files | UI Impact | Complexity |
| --- | --- | --- | --- | --- | --- | --- |
| Device & Trust State | Concrete `MockDeviceRepository` | ViewModels depend on concrete mock class; no persistent trust store | Extract `DeviceRepository` interface; inject via `AppContainer` (`BuildConfig` or real impl) | `MockDeviceRepository.kt`, `AppContainer.kt`, `DroidBridgeViewModels.kt` | None (same `StateFlow`s) | Low |
| Transfer & History State | Concrete `MockTransferRepository` | Single `ActiveTransfer?`, in-memory mock history | Extract `TransferRepository` interface; support `List<ActiveTransfer>` for multi-MacBook sessions | `MockTransferRepository.kt`, `AppContainer.kt`, `DroidBridgeViewModels.kt`, `HomeScreen.kt` | Minimal (list of active transfers) | Low–Med |
| Mock-Only Controls | Always visible in UI | `Clear`/`Restore`/`Status` cycle should not ship in release UI | Gate mock debug controls behind `BuildConfig.DEBUG` | `DevicesScreen.kt`, `HomeScreen.kt`, `HistoryScreen.kt` | Minor (hidden in release) | Low |
| Send Action | Informational Phase 1 banner | No transmit button action wired | Add `Send` action invoking `TransferRepository.sendFiles(deviceId, uris)` | `SendFilesScreen.kt`, `DroidBridgeViewModels.kt` | Low (add action button) | Low |
| Remote Folder Browsing | Static `getPlaceholderFoldersFor()` | No real folder listing or navigation stack | Replace with `RemoteBrowseRepository` suspend calls | `MockDeviceRepository.kt`, `BrowseMacScreen.kt`, `DroidBridgeViewModels.kt` | Medium (folder path + actions) | Medium |
| QR Pairing | `Add Device` placeholder `AlertDialog` | No camera or pairing handshake | Launch QR scanner route/sheet -> `PairingCoordinator` | `DevicesScreen.kt`, `DroidBridgeNavGraph.kt` | Low (new scanner route) | Medium |

---

## 6. Proposed Architecture Diagram

```text
+-------------------------------------------------------------------+
|                        Compose UI Screens                         |
|   Home | Devices | SendFiles | BrowseMac | History | Settings     |
+-------------------------------------------------------------------+
                                  |
                                  v
+-------------------------------------------------------------------+
|             ViewModels (StateFlow) + DroidBridgeNavGraph          |
+-------------------------------------------------------------------+
                                  |
                                  v
+-------------------------------------------------------------------+
|                     AppContainer (Single Module)                  |
|  - DeviceRepository <---- NsdDiscoverySource + TrustedDeviceStore |
|  - TransferRepository <-- TransferSessionManager + OkHttp/TLS1.3  |
|  - PairingCoordinator <-- CameraX/MLKit + AndroidKeystoreIdentity |
|  - SettingsRepository <-- SharedPreferences / DataStore           |
+-------------------------------------------------------------------+
```

---

## 7. Android Version Compatibility Matrix (API 26–36)

| Capability | API 26–28 (Android 8–9) | API 29–32 (Android 10–12L) | API 33 (Android 13) | API 34–35 (Android 14–15) | API 36 (Android 16) |
| --- | --- | --- | --- | --- | --- |
| **TLS 1.3** | Not guaranteed in stock provider (requires **Conscrypt** or TLS 1.2 fallback) | Native in platform `SSLSocket` | Native | Native | Native |
| **`NsdManager` Resolve** | `resolveService()` | `resolveService()` | `resolveService()` | `registerServiceInfoCallback()` (`resolveService()` deprecated) | `registerServiceInfoCallback()` |
| **Local Network Perm** | `INTERNET` | `INTERNET` | `INTERNET` (+ `NEARBY_WIFI_DEVICES` if Wi-Fi peer APIs used) | `INTERNET` (+ `NEARBY_WIFI_DEVICES`) | `RESTRICT_LOCAL_NETWORK` opt-in test (`ACCESS_LOCAL_NETWORK` enforced in API 37+) |
| **Notifications** | Implicit | Implicit | `POST_NOTIFICATIONS` runtime | `POST_NOTIFICATIONS` runtime | `POST_NOTIFICATIONS` runtime |
| **Foreground Services** | Standard FGS | Background FGS restrictions (API 31+) | Same | `foregroundServiceType` mandatory (`dataSync` / `shortService` / UIDT Jobs) | `dataSync` ~6h/24h cap (API 35+); UIDT Jobs preferred |

---

## 8. Recommended Dependencies and Alternatives

| Purpose | Recommended Candidate | Alternative(s) | Verdict |
| --- | --- | --- | --- |
| **HTTPS / Streaming Client** | **OkHttp** (with **Okio**) | `HttpURLConnection`, Ktor Client | **Recommended** — mature TLS/pinning/cancellation/streaming, small footprint |
| **TLS 1.3 on API 26–28** | **Conscrypt** (`conscrypt-android`) | Raise `minSdk` to 29, or allow TLS 1.2 on API 26–28 | **Conditional** — required only if TLS 1.3 is mandatory on API 26–28 |
| **JSON Serialization** | **kotlinx-serialization-json** | Moshi, `org.json` | **Recommended** — compile-time, Kotlin 2.2 native, no reflection |
| **Secure Preferences / Trust Store** | **Jetpack DataStore + Google Tink** (`datastore-tink`) + **Android Keystore** | `security-crypto` (**DEPRECATED**) | **Recommended** — async, avoids `EncryptedSharedPreferences` corruption |
| **Offline QR Scanning** | **CameraX** + **Bundled ML Kit Barcode Scanning** | Google Code Scanner (requires GMS), ZXing (unmaintained core) | **Recommended** — 100% offline, no GMS required |
| **mDNS / DNS-SD Discovery** | **Android `NsdManager`** (platform API) | JmDNS | **Recommended** — native, zero dependency overhead; use `ServiceInfoCallback` on API 34+ |
| **Inbound HTTPS Server** (only if Mac initiates to Android) | **NanoHTTPD** / **Ktor CIO** / raw `SSLServerSocket` | Mac-as-server only (Android client-only) | **Pending Protocol** — avoid Android inbound server unless protocol requires it |

---

## 9. Dependency Versions, Licenses, and Costs

*(Verified against Maven Central / official docs on 2026-12-13; none installed yet.)*

| Library | Latest Stable Version | License | Min API | Cost / Cloud Req | Status |
| --- | --- | --- | --- | --- | --- |
| `com.squareup.okhttp3:okhttp` (+ `okio`) | `5.5.1` (or `4.12.0` 4.x LTS) | Apache 2.0 | API 21+ | \$0 / Offline | Required for Phase 2 |
| `org.jetbrains.kotlinx:kotlinx-serialization-json` | `1.13.0` (verified Kotlin 2.2+) | Apache 2.0 | API 21+ | \$0 / Offline | Required for Phase 2 |
| `org.conscrypt:conscrypt-android` | `2.5.2` (verify latest 2.5.x at integration) | Apache 2.0 | API 16+ | \$0 / Offline | Conditional (API 26–28 TLS 1.3) |
| `androidx.datastore:datastore-preferences` + `datastore-tink` | Jetpack DataStore 1.1.x+ | Apache 2.0 | API 21+ | \$0 / Offline | Required for Phase 2 |
| `androidx.camera:camera-*` (CameraX) | `1.5.x` / `1.4.x` stable | Apache 2.0 | API 21+ | \$0 / Offline | Required for QR Pairing |
| `com.google.mlkit:barcode-scanning` (Bundled) | Bundled ML Kit | Google ML Kit ToS | API 21+ | \$0 / Offline (~2.4 MB) | Required for QR Pairing |
| Android `NsdManager` & `KeyStore` | Platform SDK | AOSP / Apache 2.0 | API 26+ | \$0 / Offline | Built-in |

---

## 10. Required Permissions Matrix

| Permission | Feature | Android Versions | Type | Requirement | Deferrable? | Denial Handling |
| --- | --- | --- | --- | --- | --- | --- |
| `INTERNET` | Local Wi-Fi HTTPS & NSD | All (API 26–36) | Manifest | Mandatory (Phase 2) | Yes (until Phase 2) | N/A |
| `ACCESS_NETWORK_STATE` / `ACCESS_WIFI_STATE` | Check active Wi-Fi before discovery | All | Manifest | Conditional (recommended) | Yes | Graceful offline banner |
| `CHANGE_WIFI_MULTICAST_STATE` | `MulticastLock` if OEM filters mDNS | All | Manifest | Conditional (only if testing shows OEM drop) | Yes | Fallback to manual/QR endpoint |
| `NEARBY_WIFI_DEVICES` (`neverForLocation`) | Wi-Fi peer/state interactions | API 33+ | Runtime | Conditional (not strictly needed for basic `NsdManager`, test on OEMs) | Yes | Explain local discovery need |
| `ACCESS_LOCAL_NETWORK` | Local socket / `.local` mDNS | API 37+ (opt-in test on API 36) | Runtime | Mandatory when targeting API 37+ | Yes | Prompt user to allow local network |
| `CAMERA` | QR pairing scanner | All | Runtime | Mandatory for QR scan | Yes (request on `Add Device`) | Rationale + Settings deep link |
| `POST_NOTIFICATIONS` | Foreground transfer / receiving progress | API 33+ | Runtime | Mandatory for visible transfer notifications | Yes | Transfers still run; prompt when needed |
| `FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_DATA_SYNC` / `RUN_USER_INITIATED_JOBS` | Active background/long transfers | API 28+ / API 34+ | Manifest | Mandatory for Phase 4 background | Yes (Phase 4) | Restrict to foreground if unavailable |
| Storage (`READ_EXTERNAL_STORAGE`, etc.) | **Not needed** | All | — | **Unnecessary** | — | Use SAF (`OpenDocument`) & `MediaStore` |

---

## 11. TLS and Android Keystore Security Assessment

- **Status:** **READY WITH CONDITIONS**
- **Device Cryptographic Identity:** Generate a non-exportable **EC P-256** (`KeyProperties.KEY_ALGORITHM_EC`) key pair inside **Android Keystore** (`AndroidKeyStore`), hardware-backed (TEE) on modern devices with optional StrongBox (`setIsStrongBoxBacked(true)` wrapped in fallback for devices without StrongBox).
- **Clear Separation of Identities:**
  1. *Application Signing Identity:* APK signature (Google/Play/release keystore) — never used for TLS.
  2. *Cryptographic Device Identity:* Persistent Android Keystore EC key pair + self-signed or app-generated X.509 certificate.
  3. *TLS Session Authentication:* Ephemeral TLS 1.3 session keys + mutual authentication (mTLS client cert or signed challenge).
  4. *Trusted MacBook Identity:* Pinned MacBook public key / SPKI SHA-256 fingerprint + persistent device ID stored in `DataStore + Tink`.
- **Certificate Pinning for Paired MacBooks:** Standard public CA pinning does not apply to local self-signed MacBook certificates. Use **custom `X509TrustManager` + `HostnameVerifier`** (or OkHttp `CertificatePinner` / SPKI hash verification) that verifies the peer's certificate public key against the paired MacBook's stored fingerprint—never disable certificate validation globally.
- **Lifecycle & Logging:** Keystore keys are wiped on app uninstall; exclude pairing secrets from Android Auto Backup (`allowBackup` / `fullBackupContent` rules) and never log tokens, keys, or raw URI/file contents.

---

## 12. QR and Share Menu Readiness

- **QR Pairing (`Add Device`):** **READY** — CameraX `PreviewView` + `ImageAnalysis` + bundled ML Kit `BarcodeScanning` provides immediate offline QR scanning. Camera permission is deferred until the user taps `Add Device`. QR payload format and handshake remain pending `Docs/PROTOCOL.md`.
- **Android Share Menu (`ACTION_SEND`, `ACTION_SEND_MULTIPLE`):** **READY** — Requires `<intent-filter>` on `MainActivity` (or a dedicated share-target activity) for `*/*` MIME types, handling both `EXTRA_STREAM` and `ClipData`, extracting metadata via existing `UriFileMetadataReader`, and showing a confirmation UI with destination MacBook selection (handling no-device and offline-device states without assuming filesystem paths or permanent URI grants).

---

## 13. Multi-MacBook and Transfer-Session Considerations

- **Status:** **READY WITH CONDITIONS**
- Evolve `MacDevice` to separate **persistent `deviceId`** (cryptographic identity) from **mutable `displayName`**, **`discoveredEndpoint`** (ephemeral IPv4/IPv6 + port, which may change on DHCP), **`availabilityState`**, **`trustState`**, and **`isSelected`**.
- Multiple MacBooks with identical display names (e.g., two `"MacBook Pro"`s) must be keyed by persistent `deviceId`, never display name.
- Evolve `ActiveTransfer` to a **`Map<String, TransferSession>`** keyed by `transferId` (and associated `deviceId`) so simultaneous outgoing/incoming transfers to different MacBooks are isolated and cancellation affects only the targeted `transferId`.

---

## 14. Large-File Handling and Integrity Verification

- **Status:** **READY**
- **>4 GB Files:** All byte counters and progress math already use `Long` (`DroidBridgeModels.kt`). Stream via `ContentResolver.openInputStream(uri)` / `openOutputStream(uri)` (or `MediaStore` `Downloads` collection on API 29+) with bounded buffers (e.g., 64 KB–256 KB), coroutine `ensureActive()` cancellation checks, and `use {}` descriptor cleanup.
- **Integrity vs. Transport Security:** TLS 1.3 provides in-transit confidentiality and authenticity; incremental **SHA-256** (`MessageDigest.getInstance("SHA-256")`) computed during streaming verifies end-to-end payload integrity before finalizing a temporary `.part` file into its final `MediaStore`/SAF destination (handling filename collisions and insufficient storage cleanly).
- **Resume Support:** Defer chunked resume to a later milestone (Phase 4) after basic streaming is verified.

---

## 15. Background Receiving Limitations

- **Status:** **READY WITH CONDITIONS** (Platform constraints require realistic UX expectations)
- **Foreground Receiving:** Reliable while DroidBridge is open.
- **Background Receiving:** On Android 12–16, apps cannot freely start foreground services from the background, `dataSync` FGS is capped (~6 hours / 24 hours on API 35+), and Doze + aggressive OEM battery savers (e.g., **Infinix XOS**, Xiaomi, Samsung) can kill idle sockets or background listeners.
- **After Force-Stop:** Android **blocks all background execution** (services, jobs, broadcasts) until the user manually relaunches the app.
- **Recommendation:** Phase 4 background receiving should use an explicit user-toggled **"Receive Mode"** (persistent notification foreground service / UIDT job) rather than promising permanent silent background availability.

---

## 16. Android–macOS Interoperability Risks

1. **Client vs. Server Role:** If Android runs an inbound HTTPS server, it must handle Android background kills, `NsdManager` registration, and local network permissions. If macOS acts as the primary server (and Android connects as client when sending/browsing, or maintains a session), Android avoids inbound server complexity—except for Mac-initiated background pushes.
2. **TLS 1.3 on API 26–28:** macOS (Apple `Network.framework` / `URLSession`) supports TLS 1.3 natively; Android API 26–28 requires Conscrypt for TLS 1.3 or protocol allowance for TLS 1.2 fallback.
3. **mDNS / IPv6 Link-Local:** `NsdManager` may resolve IPv6 link-local addresses (`fe80::...%wlan0`); both platforms must handle IPv4/IPv6 dual-stack and scope IDs cleanly.
4. **USB/MTP Independence:** Android Wi-Fi transport must remain completely decoupled from macOS's Phase 1 USB/MTP engine.

---

## 17. Common Protocol Decisions Requiring Approval

*(Prioritized; all block Phase 2 live networking until approved in `Docs/PROTOCOL.md` v1.0.)*

1. **Client/Server Roles & Connection Direction (BLOCKING):** Whether macOS is always the HTTPS server, or Android also hosts an HTTPS server for Mac-initiated pushes.
2. **TLS Version Policy for API 26–28 (BLOCKING):** Require strict TLS 1.3 everywhere (mandating Conscrypt on Android) vs. allowing TLS 1.2+ on API 26–28.
3. **Device Identity, Certificate Format & Mutual Auth (BLOCKING):** Key algorithm (e.g., EC P-256), self-signed X.509 vs. raw public key pinning, and mTLS vs. application-layer challenge-response.
4. **QR Pairing Payload, Secret & Replay Protection (BLOCKING):** Pairing token format, expiration/single-use rules, and trust establishment handshake.
5. **DNS-SD Service Type & TXT Metadata (BLOCKING):** Confirm `_droidbridge._tcp.local.` (Android `NsdManager` uses `_droidbridge._tcp`), protocol version field, and stable device ID advertisement.
6. **Port Allocation & IPv4/IPv6 Policy (BLOCKING):** Ephemeral port via DNS-SD vs. fixed port range; IPv4/IPv6 preference.
7. **JSON Metadata, Binary Streaming & Integrity Semantics (BLOCKING):** UTF-8 JSON envelope, `Long` file sizes, progress/cancellation, SHA-256 verification before completion ack, and error codes.
8. **Remote Folder Authorization & Path Safety (Phase 3 Blocking):** Folder-level permission model, path traversal prevention, and destructive-op confirmation.
9. **USB/MTP vs. Wi-Fi Separation & Cross-Platform Test Fixtures (Required before integration):** Shared test vectors for JSON/hashing/pairing.

---

## 18. Estimated Future Implementation Effort

*(Rough engineering estimates; not delivery commitments.)*

| Milestone / Workstream | Estimate | Dependencies |
| --- | --- | --- |
| Repository integration prep (interfaces + `AppContainer`) | 4–6 hours | Approved M2-B |
| NSD service discovery (`NsdManager` + `ServiceInfoCallback`) | 8–12 hours | Approved `PROTOCOL.md` v1.0 |
| Android Keystore identity + `DataStore+Tink` + QR pairing | 16–24 hours | Approved `PROTOCOL.md` v1.0 |
| Authenticated HTTPS/TLS 1.3 transport (OkHttp) | 12–18 hours | Approved `PROTOCOL.md` v1.0 |
| Bidirectional file transfer + SHA-256 + multi-session | 16–24 hours | Transport + protocol |
| Android Share Menu (`ACTION_SEND` / `SEND_MULTIPLE`) | 6–10 hours | Send Files + Transport |
| Remote folder browsing (Phase 3) | 12–18 hours | Approved Phase 3 protocol |
| Background receiving mode (Phase 4) | 12–16 hours | Phase 2–3 stable |
| Cross-platform Android–macOS + security/regression QA | 16–24 hours | Both macOS & Android builds |

---

## 19. Additional Mandatory Costs

- **Mandatory Software / API / Cloud Costs:** **\$0** (Zero).
- All evaluated libraries (OkHttp, Okio, kotlinx-serialization-json, Conscrypt, CameraX, DataStore/Tink) are Apache 2.0; ML Kit Bundled Barcode Scanning is free under Google ML Kit Terms of Service. Offline-first, zero cloud servers, zero accounts, existing hardware only.

---

## 20. Blockers and Unresolved Questions

1. **BLOCKER:** `Docs/PROTOCOL.md` is at v0.0 (`DRAFT — NOT APPROVED FOR IMPLEMENTATION`). No Phase 2 networking may start until Master Control approves v1.0.
2. **UNRESOLVED:** TLS 1.3 on API 26–28 (bundle Conscrypt vs. allow TLS 1.2 fallback on API 26–28 vs. raise `minSdk` to 29).
3. **UNRESOLVED:** Whether Android must expose an inbound HTTPS server or operate purely as a client/session initiator.

---

## 21. Authoritative References (Verified 2026-12-13)

- Android `NsdManager` & `ServiceInfoCallback` (API 34+): https://developer.android.com/reference/android/net/nsd/NsdManager
- Android Local Network Protections (`RESTRICT_LOCAL_NETWORK` / `ACCESS_LOCAL_NETWORK`): https://developer.android.com/privacy-and-security/local-network-permission
- Android Foreground Services & User-Initiated Data Transfer Jobs (API 34–36): https://developer.android.com/develop/background-work/services/fgs
- Android `security-crypto` deprecation & DataStore + Tink (`datastore-tink`): https://developer.android.com/topic/libraries/architecture/datastore
- OkHttp Releases & Apache 2.0 License: https://square.github.io/okhttp/
- `kotlinx.serialization` (`1.13.0`, Apache 2.0): https://kotlinlang.org/docs/serialization.html
- Conscrypt (BoringSSL JSP, Apache 2.0): https://github.com/google/conscrypt
- CameraX (`developer.android.com/training/camerax`) & ML Kit Barcode Scanning (Bundled vs Play Services): https://developers.google.com/ml-kit/vision/barcode-scanning/android

---

## 22. Final Readiness Verdict

**READY WITH CONDITIONS** — Android Phase 1 (`1a35680`) is verified, clean, and architecturally ready for Phase 2. Implementation of networking, discovery, QR pairing, and cryptographic identity remains **strictly blocked** until Master Control approves `Docs/PROTOCOL.md` v1.0 and resolves the API 26–28 TLS 1.3 and client/server role decisions.
