# DroidBridge — Text Bridge Protocol v1.0

- **Status:** APPROVED FOR IMPLEMENTATION
- **Version:** 1.0
- **Transport Baseline:** [PROTOCOL.md](PROTOCOL.md) (v1.0)
- **Capability Identifier:** `text_bridge_v1`

---

## 1. Architecture & Transport

- **macOS** is the sole HTTPS server. **Android** is the sole HTTP client.
- All Text Bridge traffic reuses the existing Protocol v1.0 transport:
  - DNS-SD discovery (`_droidbridge._tcp.local.`), QR/manual fallback, and scoped IPv6/IPv4 routing.
  - Peer-pinned TLS (`1.3` on API 29+, `1.2 ECDHE_ECDSA + AES-GCM` on API 26–28) with SPKI pinning.
  - Per-pair bearer authentication (`Authorization: Bearer <token>`).
  - HTTP/1.1, no redirects, no proxies, no plaintext HTTP.
- Every endpoint under `/v1/text/*` **MUST** require valid bearer authentication and derive `pairId` strictly from the authenticated credential.

---

## 2. Capability Negotiation & Legacy Compatibility

- `GET /v1/info` advertises `"text_bridge_v1"` in the `capabilities` array when the peer supports Text Bridge:
  ```json
  {
    "v": 1,
    "macId": "<UUIDv4>",
    "displayName": "MacBook Air",
    "protocolVersion": "1.0",
    "capabilities": ["transfer_v1", "remote_fs_v1", "text_bridge_v1"]
  }
  ```
- Legacy peers without `"text_bridge_v1"` remain fully compatible for pairing, file transfers, and remote browsing. Clients **MUST NOT** send `/v1/text/*` requests to peers that do not advertise `"text_bridge_v1"` (or must treat `404`/`501` as unsupported).

---

## 3. Endpoints

### 3.1 Submit Android-to-Mac Text Message

- **Method & Path:** `POST /v1/text/messages`
- **Request Body (`application/json; charset=utf-8`):**
  ```json
  {
    "v": 1,
    "messageId": "<UUIDv4>",
    "text": "<UTF-8 plain text>",
    "createdAtEpochMs": 1765800000000
  }
  ```
- **Validation Rules:**
  - `v` must be `1`.
  - `messageId` must be a valid UUIDv4 string.
  - `text` must be non-empty and **MUST NOT** be whitespace-only (`text.trim().isEmpty()` -> HTTP `400`).
  - `text` UTF-8 encoded byte length **MUST NOT** exceed `65536` bytes (64 KiB) (exceeding -> HTTP `413`).
  - Original whitespace, leading/trailing spaces/newlines, Unicode (e.g., Hindi/Devanagari), emojis, URLs, and code formatting **MUST** be preserved verbatim.
  - `createdAtEpochMs` must be a positive 64-bit integer.
- **Deduplication & Responses:**
  - Queues and deduplication are strictly scoped by `(pairId, messageId)`.
  - **New submission:** HTTP `201 Created`
    ```json
    {
      "v": 1,
      "messageId": "<UUIDv4>",
      "state": "accepted"
    }
    ```
  - **Identical retry** (same `pairId`, `messageId`, and exact `text`): HTTP `200 OK` with the same `"accepted"` body.
  - **Conflicting duplicate** (same `pairId` and `messageId`, different `text`): HTTP `409 Conflict` with standard protocol error envelope (`{"v":1,"error":{"code":"conflict","message":"..."}}`).
  - **Queue full** (more than 50 pending messages for `pairId`): HTTP `429 Too Many Requests` (or `507` if storage/memory bounded).
  - **Unauthorized:** HTTP `401 Unauthorized`.

### 3.2 Poll Mac-to-Android Inbox

- **Method & Path:** `GET /v1/text/inbox`
- **Behavior:**
  - Android polls `GET /v1/text/inbox` approximately every `2` seconds while the app is in the foreground (no unauthorized background polling).
  - Returns unacknowledged, non-expired messages queued by this Mac for the authenticated `pairId`.
- **Response (`200 OK`, `application/json; charset=utf-8`):**
  ```json
  {
    "v": 1,
    "messages": [
      {
        "v": 1,
        "messageId": "<UUIDv4>",
        "text": "<UTF-8 plain text>",
        "createdAtEpochMs": 1765800000000
      }
    ]
  }
  ```
- **Queue Bounds & Expiry:**
  - Maximum `50` pending messages per `pairId` in each direction.
  - Pending messages expire after `10` minutes (`600,000` ms) if unacknowledged.
  - Mac-to-Android delivery is confirmed **only** after Android sends `POST /v1/text/messages/{messageId}/ack`.

### 3.3 Acknowledge Mac-to-Android Delivery

- **Method & Path:** `POST /v1/text/messages/{messageId}/ack`
- **Request Body:** Empty or `{}` (`application/json`).
- **Response (`200 OK`):**
  ```json
  {
    "v": 1,
    "messageId": "<UUIDv4>",
    "state": "delivered"
  }
  ```
- **Idempotency & Isolation:**
  - Acknowledging an already-delivered message for the same `(pairId, messageId)` returns HTTP `200 OK` with `"state": "delivered"`.
  - Acknowledging a `messageId` belonging to a different `pairId` or unknown/expired `messageId` returns HTTP `404 Not Found`.

---

## 4. Privacy & Security Requirements

- **No Automatic Clipboard Access:** Neither platform may run background clipboard monitors, silent clipboard sync, or automatic clipboard replacement. Clipboard Paste and Copy must occur only on explicit foreground user action.
- **No Automatic Execution:** Received text is plain UTF-8 text. Never auto-open URLs or execute commands.
- **Memory-Only Recent History on Android:** Android keeps at most `20` recent received text entries in memory only (no permanent disk history of text messages).
- **Revocation & Isolation:** Revoking a pairing (`DELETE /v1/pairing` or local removal) immediately clears all pending/cached text state for that `pairId`.
- **No Secret/Content Logging:** Message contents and clipboard contents must never be written to system logs or diagnostic files.
