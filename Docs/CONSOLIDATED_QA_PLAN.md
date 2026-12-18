# DroidBridge — Consolidated Integration QA Plan

**Status:** `AUTHORIZED FOR EXECUTION` (Internal Feature Freeze)  
**Shared Protocol Baseline:** `5cd97ed1dd3156e0c9ba439e2744323eb6a3c33b` (`Docs/PROTOCOL.md` v1.0, `Docs/PHASE_3_PROTOCOL.md` v1.1, `Docs/TEXT_BRIDGE_PROTOCOL.md` v1.0, `Docs/PHASE_4_PROTOCOL.md` v1.0, `Docs/STORAGE_AUTHORIZATION.md`, `Docs/UI_UX_DESIGN_SYSTEM.md`)  
**Frozen Testing Baseline:** See [QA_ARTIFACT_BASELINE.json](../Shared/QA_ARTIFACT_BASELINE.json)  
**Defect Tracker:** [QA_DEFECT_TRACKER.md](QA_DEFECT_TRACKER.md)

---

## 1. Execution & Safety Rules

- **No New Features:** Only bug fixes, security hardening, and regression corrections are authorized during QA.
- **Preserve Existing User Data:** Install Android updates in place (`adb install -r`) to preserve trusted pairings, folder grants, settings, and transfer history. Never clear app data without explicit authorization. Clean-install verification uses a separate test device or isolated emulator.
- **Preserve Stable macOS USB (`1.0.2`):** Keep `/Applications/DroidBridge.app` (`1.0.2`, build `3`) untouched while testing `1.4.0-phase4-test` (build `30`).
- **Isolated Mutation Sandbox:** Run remote filesystem mutation tests (`upload`, `mkdir`, `rename`, confirmed `delete`) **only** against disposable test folders (e.g., `DroidBridge_QA_Sandbox/`) containing synthetic test files. Never run destructive tests against personal files.
- **Production Security Gates:** Keep `RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED = false` (Android) and `RemoteFsCoordinator.productionMutationsEnabled == false` (macOS) until both platforms satisfy every mandatory security and interoperability gate.

---

## 2. QA-1 — Installation, Artifact Verification & Connectivity

| ID | Test Case | Scope / Acceptance Criteria |
| --- | --- | --- |
| QA-1.1 | Frozen artifact verification | Verify Android `0.5.4` (`sideload` + `standard`) APK v2 signatures, `minSdk=26`, `targetSdk=36`, SHA-256 hashes, and macOS `1.4.0-phase4-test` DMG `hdiutil verify` + `codesign --verify --deep --strict`. |
| QA-1.2 | In-place & clean installation | In-place `adb install -r` on `Infinix_X6871` preserves pairings/grants/history; clean install on separate device/emulator completes onboarding cleanly. |
| QA-1.3 | QR pairing & trust lifecycle | DNS-SD discovery (`_droidbridge._tcp`), QR scan, explicit Mac approval, `GET /v1/info` `200 OK`, trusted reconnect across restarts/port changes, and `DELETE /v1/pairing` revocation. |
| QA-1.4 | Multi-device & network topology | Simultaneous independent sessions, MacBook Air + MacBook Pro switching, local Wi-Fi without internet, mobile hotspot, and 5G + Wi-Fi coexistence. |

---

## 3. QA-2 — Core Functionality

| ID | Test Case | Scope / Acceptance Criteria |
| --- | --- | --- |
| QA-2.1 | Bidirectional file & folder transfers | Android→Mac and Mac→Android transfers, `0`-byte files, multi-file batches, `> 4 GiB` (`4294967297` bytes) streaming, and byte-for-byte SHA-256 verification. |
| QA-2.2 | Transfer edge cases & recovery | Mid-stream cancellation cleanup, duplicate filename conflicts (`Keep Both`, `Skip`, `Cancel`), `507 INSUFFICIENT_STORAGE`, and interrupted transfer recovery. |
| QA-2.3 | Android Share Menu | `ACTION_SEND` (single image/document/text) and `ACTION_SEND_MULTIPLE` from Gallery and Files on cold and warm launch. |
| QA-2.4 | Remote browsing & storage access | Browse Mac & Phone Storage Access (`selected_folder` default `read_only`, `read_write`, `allowDelete`, optional API 30+ `shared_storage`), cursor pagination, in-directory search, thumbnails (`<= 256 KiB`), and `> 25 MiB` preview confirmation (`<= 128 MiB`). |
| QA-2.5 | Remote mutations (sandboxed QA only) | Inside disposable `DroidBridge_QA_Sandbox/`: authorized `upload`, `mkdir`, `rename` (with stale-item check), confirmed `delete` (non-empty dir `409 CONFLICT`), and `403 DENIED` when `read_only` or `allowDelete=false`. |
| QA-2.6 | Text Bridge & macOS Desktop UX | Bidirectional Text Bridge with Unicode/emoji/whitespace preservation, Paste/Copy, macOS drag-and-drop, clipboard, Quick Look, MenuBarExtra, and USB/MTP `1.0.2` regression. |

---

## 4. QA-3 — Reliability, Background & Security

| ID | Test Case | Scope / Acceptance Criteria |
| --- | --- | --- |
| QA-3.1 | Background & screen-lock soak | 5-, 15-, and 30-minute background and screen-lock connectivity retention with `Background Availability` ON (`Connected` / `Reconnecting` / `Offline` lease accuracy). |
| QA-3.2 | Background Text Bridge benchmark | `>= 20` foreground + `>= 20` other-app-active + `>= 20` screen-lock deliveries on stable LAN: `100%` delivery, `0` duplicates, `p95 <= 5s`, `max <= 10s`, plus `Copy Text` / `Open` notification actions. |
| QA-3.3 | Background file offers & screen-off receiving | `>= 10` background file offers; notification `Review` / `Accept` / `Decline` actions; screen-off transfer completion with SHA-256 integrity. |
| QA-3.4 | Lifecycle, recovery & battery | Notification permission denial/recovery, explicit `Stop` (`unavailable` heartbeat), force-stop expectations, Mac restart/sleep-wake, Wi-Fi/IP/port change recovery, and 60-minute idle battery measurement. |
| QA-3.5 | Security & containment | Pinned TLS / SPKI validation, pair isolation (`404`), heartbeat replay/stale-sequence `409` rejection, `Android/data` / `Android/obb` / system / symlink / `..` traversal rejection, and immediate `401`/`403` revocation cleanup. |
| QA-3.6 | Appearance modes | Visual verification of Dark (default), Light, and System appearance modes across Concept 02 Liquid Glass screens. |

---

## 5. Mandatory Release Gates

Production release authorization requires:
1. `0` open `P0` or `P1` defects in [QA_DEFECT_TRACKER.md](QA_DEFECT_TRACKER.md).
2. All `QA-1`, `QA-2`, and `QA-3` physical cross-platform gates marked **PASS** on the final frozen builds.
3. Explicit Master Control approval before enabling production remote mutations or merging release builds into `main`.
