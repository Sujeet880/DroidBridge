# DroidBridge — Changelog

## [Unreleased]

### Evidence-Led QA Bug-Fix Batch 02 Reconciliation (2026-12-18)

- Updated `Docs/QA_DEFECT_TRACKER.md` with Round 2 findings: registered provisional `DB-QA-009` (trusted-pair reset caused by running instrumentation on physical device), updated `DB-QA-004`/`DB-QA-008` (`Android 0.5.6` `6410305`, `macOS` build `32` `09e0280`), and recorded `DB-QA-003`/`DB-QA-006` macOS build `32` fixes.
- Updated `Shared/QA_ARTIFACT_BASELINE.json` and `Docs/FEATURE_TRACKER.md` to `Android 0.5.6` (build `35`, `6410305`) and `macOS 1.4.0-phase4-qa` (build `32`, `09e0280`).

### Consolidated QA Bug-Fix Batch 01 Reconciliation (2026-12-18)

- Updated `Docs/QA_DEFECT_TRACKER.md` with Round 1 findings (`DB-QA-003` through `DB-QA-008`), duplicate root-cause links, and Batch 01 fixes (`Android 0.5.5` `09d27a5` for `DB-QA-004`/`DB-QA-005`/`DB-QA-007`/`DB-QA-008`; `macOS 1.4.0-phase4-qa` `5e14e9f` build `31`).
- Updated `Shared/QA_ARTIFACT_BASELINE.json` and `Docs/FEATURE_TRACKER.md` to `Android 0.5.5` (build `34`, `09d27a5`) and `macOS 1.4.0-phase4-qa` (build `31`, `5e14e9f`).

### Consolidated Integration QA Plan & Frozen Artifact Baseline (2026-12-18)

- Added `Docs/CONSOLIDATED_QA_PLAN.md` (QA-1 installation/connectivity, QA-2 core functionality, QA-3 reliability/background/security, isolated mutation sandbox rules, and release gates).
- Added `Shared/QA_ARTIFACT_BASELINE.json` recording frozen testing artifacts (`Android 0.5.4` build `33` `b28691a`, `macOS 1.4.0-phase4-test` build `30` `334b8bc`, preserved `macOS USB 1.0.2` build `3`) and verified SHA-256 hashes.
- Added `Docs/QA_DEFECT_TRACKER.md` with P0–P3 severity definitions and tracked defects (`DB-QA-001`, `DB-QA-002`).
- Reconciled `Docs/FEATURE_TRACKER.md` across Phases 1–4, Text Bridge, and security-gated remote mutations.

### Phase 4 Background Connectivity, Storage Authorization & Design System Approved (2026-12-16)

- Approved `Docs/PHASE_4_PROTOCOL.md` (`background_v1` capability, `POST /v1/background/heartbeat`, 15s heartbeat / 45s lease / 90s offline semantics, monotonic sequence & idempotency rules, background file/text delivery invariants).
- Added `Docs/PHASE_4_ROADMAP.md` (B1–B4 milestones and acceptance gates).
- Added `Docs/UI_UX_DESIGN_SYSTEM.md` (Concept 02 — Liquid Glass production design tokens and component rules).
- Added `Docs/STORAGE_AUTHORIZATION.md` (`selected_folder` vs optional API 30+ `shared_storage` with mandatory exclusions and mutation security gates).
- Added `Shared/BACKGROUND_V1_FIXTURES.json` with deterministic interoperability fixtures.

### Text Bridge Protocol v1.0 Approved (2026-12-15)

- Approved `Docs/TEXT_BRIDGE_PROTOCOL.md` (v1.0: additive `text_bridge_v1` capability, `POST /v1/text/messages`, `GET /v1/text/inbox`, `POST /v1/text/messages/{messageId}/ack`, 64 KiB UTF-8 limit, 50 pending/pair, 10-minute expiry, ~2s foreground polling, and privacy/no-clipboard-monitoring guarantees).
- Added `Docs/TEXT_BRIDGE_ROADMAP.md` (TB-1 through TB-3 milestones and acceptance gates).
- Added `Shared/TEXT_BRIDGE_FIXTURES.json` with deterministic interoperability fixtures.

### Phase 3 Remote Filesystem Protocol Finalized (2026-12-15)

- Finalized `Docs/PHASE_3_PROTOCOL.md` (Protocol v1.1: in-directory search, cursor expiry, safe rename, `allowDelete`-gated delete with non-empty dir rejection, preview bounds, mutation deduplication, and shared concurrency).
- Updated `Docs/PHASE_3_ROADMAP.md` (R1–R4 milestones and acceptance gates).
- Added `Shared/REMOTE_V1_1_FIXTURES.json` with deterministic Phase 3 interoperability fixtures.

### Protocol v1.0 Approved (2026-12-13)

- Approved `Docs/PROTOCOL.md` (v1.0, `APPROVED FOR IMPLEMENTATION`) via Master Control.
- Added `Docs/PHASE_2_ROADMAP.md` (W1–W4 milestones and acceptance gates).
- Added `Shared/WIFI_V1_FIXTURES.json` with deterministic interoperability fixtures.

### Initialized (2026-12-13)

- Initialized DroidBridge monorepo structure (`macOS/`, `Android/`, `Shared/`, `Docs/`).
- Added `Docs/MASTER_SPEC.md` (v1.0, Approved).
- Added `Docs/PROTOCOL.md` (v0.0, DRAFT — NOT APPROVED FOR IMPLEMENTATION).
- Added `Docs/FEATURE_TRACKER.md`, `Docs/TEST_PLAN.md`, `Docs/DEVELOPMENT_WORKFLOW.md`, and `README.md`.
- Added root `AGENTS.md` with multi-agent governance rules.
- Added combined macOS and Android `.gitignore`.
- Initialized `main`, `dev/macos`, and `dev/android` branches.
