# DroidBridge — Feature Tracker

Tracks implementation and verification status across **macOS** (`dev/macos` `334b8bc`, `1.4.0-phase4-test` build `30`, plus preserved USB `1.0.2` build `3`) and **Android** (`dev/android` `b28691a`, `0.5.4` build `33`) against [MASTER_SPEC.md](MASTER_SPEC.md) and [CONSOLIDATED_QA_PLAN.md](CONSOLIDATED_QA_PLAN.md).

Status legend:
- `Verified`: Automated + physical acceptance verified on the applicable platform/baseline.
- `Implemented (Historically Verified; Current-Build Acceptance Pending)`: Implemented and previously verified on an earlier build; requires consolidated re-verification on frozen `0.5.4` / `1.4.0-phase4-test`.
- `Implemented (Current-Build Acceptance Pending)`: Implemented and unit/instrumentation tested; physical cross-platform QA pending.
- `Security-Gated`: Implemented behind `RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED = false` / `RemoteFsCoordinator.productionMutationsEnabled = false` until R4/B4 security gates pass.

## Phase 1 — USB Transfer and Android Foundation

### macOS (Phase 1 / USB `1.0.2`)

| Feature | Status | Notes |
| --- | --- | --- |
| Native Swift & SwiftUI app shell | Verified | `com.droidbridge.macos` (`1.0.2` Build `3` in `/Applications`) |
| MTP USB file transfer engine & auto-detection | Verified | `DroidBridgeCore` + `libmtp 1.1.23`; physical `Infinix_X6871` verified |
| Dual-pane Mac & Android file browser, drag/drop, copy/paste, multi-select | Verified | Physical USB/MTP + `100/100` thumbnail benchmark |
| Create folder, rename & delete (with confirmation), progress, Light/Dark mode | Verified | Conflict dialog & Quick Look included; clean-Mac spot-check pending |
| Personal-use DMG distribution (`DroidBridge-1.0.2-arm64-USB.dmg`) | Verified | SHA-256 `1117b9610a1f0f3aa7595f26b54c1e93ba5c5c2d2411106b4ea10dfd5310d0d1` |

### Android (Phase 1)

| Feature | Status | Notes |
| --- | --- | --- |
| Native Kotlin, Jetpack Compose & Liquid Glass UI shell | Verified | Upgraded to Concept 02 Liquid Glass (`v0.5.4`, `minSdk=26`, `targetSdk=36`) |
| Navigation, trusted-device UI, SAF file picker, History & Settings | Verified | Phase 1 accepted `1a35680`; API 26/29/37 instrumentation passing on `b28691a` |

## Phase 2 — Wi-Fi Transfer (`PROTOCOL.md` v1.0)

| Feature | Platform | Status | Notes |
| --- | --- | --- | --- |
| Secure local-network communication & pinned TLS/SPKI | Both | Verified | Scoped IPv6 + IPv4 fallback + `PeerPinnedTls` |
| Automatic DNS-SD discovery & QR secure pairing | Both | Verified | Physical QR pairing & `GET /v1/info` `200 OK` |
| Trusted-device management & revocation | Both | Implemented (Historically Verified; Current-Build Acceptance Pending) | Remote `401`/`403` cleanup hardened in `0.5.4` |
| Two-way Wi-Fi file transfer & SHA-256 integrity | Both | Implemented (Historically Verified; Current-Build Acceptance Pending) | Edge cases (`0`-byte, `>4 GiB`, collisions, cancel) in `QA-2` |
| Android system Share Menu (`ACTION_SEND` / `ACTION_SEND_MULTIPLE`) | Android | Implemented (Historically Verified; Current-Build Acceptance Pending) | Image, multi-file, document & text sharing |
| Mac drag/drop, clipboard & unified USB/Wi-Fi UI | macOS | Implemented (Historically Verified; Current-Build Acceptance Pending) | Pending consolidated regression with `1.4.0-phase4-test` |
| Multi-MacBook support & independent sessions | Both | Implemented (Current-Build Acceptance Pending) | Pending two-Mac physical QA (`QA-1.4`) |

## Phase 3 — Remote File Access (`PHASE_3_PROTOCOL.md` v1.1) & Text Bridge (`TEXT_BRIDGE_PROTOCOL.md` v1.0)

| Feature | Platform | Status | Notes |
| --- | --- | --- | --- |
| Android browse MacBook folders (search, sort, pagination, thumbnails, preview) | Both | Implemented (Historically Verified; Current-Build Acceptance Pending) | `BrowseMacScreen` + `/v1/fs/mac/*` |
| MacBook browse Android folders (`selected_folder` SAF grants & relay) | Both | Implemented (Historically Verified; Current-Build Acceptance Pending) | `PhoneStorageAccessScreen` + `AndroidRemoteFsRelay` |
| Remote upload, `mkdir`, `rename` & `allowDelete`-gated `delete` | Both | Security-Gated | Disabled in production (`REMOTE_MUTATIONS_ENABLED = false`); sandbox QA only |
| Bidirectional Text Bridge & Unicode/whitespace preservation | Both | Implemented (Historically Verified; Current-Build Acceptance Pending) | `text_bridge_v1` + `256 KiB` bounded inbox batching |

## Phase 4 — Background Connectivity, Storage & Packaging (`PHASE_4_PROTOCOL.md`)

| Feature | Platform | Status | Notes |
| --- | --- | --- | --- |
| `ConnectionSupervisor`, `connectedDevice` FGS & `POST /v1/background/heartbeat` | Both | Implemented (Current-Build Acceptance Pending) | Short smoke verified `0.5.2`/`0.5.3`; 5/15/30m soak pending |
| Background file offers (`Review`/`Accept`/`Decline`) & screen-off receiving | Both | Implemented (Current-Build Acceptance Pending) | Pending `>= 10` background offers & SHA-256 screen-off QA |
| Background Text Bridge notifications & delivery latency | Both | Implemented (Current-Build Acceptance Pending) | Suppression fixed `0.5.3`, poll dispatch `0.5.4`; 20/20/20 benchmark pending |
| Optional API 30+ `shared_storage` (`sideload` vs `standard` SAF-only flavor) | Android | Implemented (Current-Build Acceptance Pending) | `67/67` unit tests & `26/26` API 26/29/37 instrumentation passing |
| macOS `MenuBarExtra` integration | macOS | Implemented (Current-Build Acceptance Pending) | Added in `334b8bc` (`1.4.0-phase4-test` Build `30`) |
| Final release APK and combined USB + Wi-Fi DMG packaging | Both | Implemented (Current-Build Acceptance Pending) | Held until consolidated QA gates pass |
