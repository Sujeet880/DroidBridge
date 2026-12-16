# DroidBridge — Phase 4 Background Connectivity Protocol (`background_v1`)

**Status:** `APPROVED FOR IMPLEMENTATION` (Master Control Final Authorization, 2026-12-16)  
**Additive Capability:** `background_v1` (advertised via authenticated `GET /v1/info`)  
**Compatibility:** Backward-compatible with Protocol v1.0 (`Docs/PROTOCOL.md`), Phase 3 Protocol v1.1 (`Docs/PHASE_3_PROTOCOL.md`), and Text Bridge v1.0 (`Docs/TEXT_BRIDGE_PROTOCOL.md`).

---

## 1. Architecture & Transport Invariants

- macOS remains the sole HTTPS server; Android remains the sole HTTP client. No inbound Android server is permitted.
- All requests use existing authenticated HTTPS/1.1, pinned TLS leaf certificate / SPKI validation, and pair-scoped bearer credentials.
- Background Availability on Android defaults **OFF** and requires explicit user activation while the Activity is visible, backed by a single application-scoped connection supervisor and a user-controlled `connectedDevice` foreground service with an ongoing notification (`Open` and `Stop`).
- Legacy peers not advertising `background_v1` remain supported in foreground-only mode.

---

## 2. Heartbeat Endpoint (`POST /v1/background/heartbeat`)

### Request Schema

```json
{
  "v": 1,
  "sessionId": "<UUIDv4>",
  "sequence": 1,
  "mode": "background",
  "receivingEnabled": true,
  "notificationsEnabled": true
}
```

- `v`: integer `1`.
- `sessionId`: client-generated UUIDv4 identifying the current supervisor session.
- `sequence`: strictly positive monotonic integer (`>= 1`) per `sessionId`.
- `mode`: `"foreground" | "background" | "unavailable"`.
- `receivingEnabled`: boolean indicating whether incoming receiving is enabled.
- `notificationsEnabled`: boolean indicating whether OS notifications are currently permitted.

### HTTP 200 Response Schema

```json
{
  "v": 1,
  "sessionId": "<UUIDv4>",
  "acceptedSequence": 1,
  "leaseSeconds": 45,
  "heartbeatIntervalSeconds": 15,
  "pendingFileOffers": 0,
  "pendingTextMessages": 0
}
```

---

## 3. Lease, State & Sequence Semantics

- **Heartbeat interval:** `15` seconds (`heartbeatIntervalSeconds = 15`).
- **Lease duration:** `45` seconds (`leaseSeconds = 45`).
- **Connection states:**
  - `Connected`: valid active lease within `45` seconds of last accepted heartbeat.
  - `Reconnecting`: missing heartbeat between `45` and `90` seconds.
  - `Offline`: missing heartbeat for `> 90` seconds.
  - `Unavailable`: explicit `mode = "unavailable"` or `receivingEnabled = false`.
- **Sequence & Retry Rules:**
  - Strictly increasing `sequence` extends the active lease.
  - Identical retry (`sessionId` + `sequence` + identical payload) returns HTTP 200 idempotently with current state but **must not** extend a stale lease.
  - Lower `sequence` or conflicting payload for the same `(sessionId, sequence)` is rejected (`409 Conflict` / `400 Bad Request`).
  - Retired `sessionId` (after explicit `"unavailable"` stop or newer session) is rejected (`409 Conflict`); client starts a fresh UUIDv4 `sessionId` on next activation or verified server restart.
  - Any `401 Unauthorized` / `403 Forbidden` stops affected peer activity immediately without blind retry.

---

## 4. Polling, Reconnection & Backoff

- **Active polling:** `~2` seconds when foregrounded or when pending offers/messages/transfers are active.
- **Idle background polling:** maximum `5` seconds interval when `background_v1` session is active and idle.
- **Reconnect backoff:** `1s, 2s, 4s, 8s, 16s`, capped at `30s` with jitter; suspend futile polling when OS network callbacks report no local connectivity.
- **Changed IP/port & server restart:** Re-resolve via bounded DNS-SD discovery and existing pinned TLS verification; start a fresh `sessionId` on verified server restart.
- **Streaming isolation:** Long-polling, heartbeats, file transfers, remote filesystem relay, and Text Bridge use independent non-blocking paths.

---

## 5. Background File Offers & Text Bridge Delivery

- **Incoming File Offers:** Reuse W2 endpoints; native notification provides `Review`, `Accept`, and `Decline` via immutable `PendingIntent`s. Revalidate pair trust, offer expiry, and destination authorization before execution. Never silently auto-accept.
- **Text Bridge Delivery:** Reuse `POST /v1/text/messages`, `GET /v1/text/inbox`, and `POST /v1/text/messages/{messageId}/ack`.
  - Limits: `64 KiB` UTF-8 per message, `50` pending messages per pair, `10`-minute expiry, `256 KiB` bounded inbox batch (oldest-first complete messages + optional `hasMore`).
  - **Ack-after-register:** Android registers received message content in memory-only storage before sending `/ack`; failed ACKs retry with the same `messageId`.
  - **Deduplication & Privacy:** Deduplicate by `(pairId, messageId)`. Preserve exact Unicode/whitespace. Never log message contents or monitor clipboard automatically. Clear pair messages and notifications immediately on revocation.

---

## 6. Additive Grant Scope (`selected_folder` / `shared_storage`)

- Folder grants in `PUT /v1/fs/android/grants` support optional `"scope": "selected_folder" | "shared_storage"` (absent defaults to `"selected_folder"`).
- See `Docs/STORAGE_AUTHORIZATION.md` for mandatory exclusions, containment, and remote mutation security gates.
