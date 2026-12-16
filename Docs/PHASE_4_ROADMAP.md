# DroidBridge — Phase 4 Implementation Roadmap

**Baseline:** Protocol v1.0 (`Docs/PROTOCOL.md`), Phase 3 v1.1 (`Docs/PHASE_3_PROTOCOL.md`), Text Bridge v1.0 (`Docs/TEXT_BRIDGE_PROTOCOL.md`), and Phase 4 v1.0 (`Docs/PHASE_4_PROTOCOL.md`).

---

## Milestones & Acceptance Gates

### B1 — Shared Specification & Fixture Publication
- Merge documentation-only PR #2 (`Docs/PHASE_3_PROTOCOL.md`) and PR #3 (`Docs/TEXT_BRIDGE_PROTOCOL.md`) into `main`.
- Publish `Docs/PHASE_4_PROTOCOL.md`, `Docs/PHASE_4_ROADMAP.md`, `Docs/UI_UX_DESIGN_SYSTEM.md`, `Docs/STORAGE_AUTHORIZATION.md`, and `Shared/BACKGROUND_V1_FIXTURES.json`.
- Gate: Valid JSON fixtures, merged `main` SHA verified, `dev/android` synchronized.

### B2 — Connection Supervisor, Foreground Service & Heartbeat (`background_v1`)
- Move connection lifecycle ownership from Activity `ON_STOP` to one application-scoped connection supervisor.
- Add user-controlled `connectedDevice` foreground service (default OFF, explicit Activity start, ongoing notification with `Open` & `Stop`, `minSdk 26`).
- Implement `POST /v1/background/heartbeat` (`15s` interval, `45s` Connected / `45–90s` Reconnecting / `>90s` Offline / Unavailable, monotonic sequence, idempotent retry, `unavailable` on Stop).
- Gate: Unit, fixture, lifecycle, duplicate-polling, and API 26/29/37 instrumentation tests pass.

### B3 — Background Delivery, Full Shared Storage & Mutation Security Gates
- Background incoming file notifications (`Review`, `Accept`, `Decline` with immutable `PendingIntent`s & revalidation) and screen-off transfer continuation.
- Background Text Bridge delivery with ack-after-register, deduplication, inbox batching, and revocation cleanup.
- Optional API 30+ `shared_storage` (`MANAGE_EXTERNAL_STORAGE` personal-use/sideload opt-in) alongside default `selected_folder` SAF mode with strict exclusions and remote mutation security gate verification.
- Gate: All storage containment, revocation, and mutation security tests pass; production mutations remain gated until both platforms pass.

### B4 — Physical Interoperability, Latency & Battery Acceptance
- Verify 5/15/30-minute background/screen-lock retention, Wi-Fi interruption, 2-Mac isolation, server restart, IP/port recovery, and explicit Stop.
- Reliability targets on stable LAN: `>= 20` foreground + `>= 20` active-other-app + `>= 20` screen-lock text deliveries (target 100%, zero duplicates, p95 <= 5s, max <= 10s), `>= 10` background file offers, screen-off file transfer SHA-256 verification, and 60-minute idle battery measurement.
