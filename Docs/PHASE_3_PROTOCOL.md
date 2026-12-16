# DroidBridge — Phase 3 Remote Filesystem Access Protocol

- **Protocol Version:** 1.1 (Backward-Compatible Extension to [PROTOCOL.md](PROTOCOL.md) v1.0)
- **Status:** APPROVED FOR IMPLEMENTATION (Finalized)
- **Approved Date:** 2026-12-15
- **Authority:** Master Control

---

## 1. Backward Compatibility & Transport Preservation

- **Protocol v1.0 Compatibility:** All Protocol v1.0 pairing, discovery, transfer, and error contracts (`"v": 1`) remain unchanged and mandatory.
- **Zero Inbound Android Server:** macOS remains the **sole HTTPS server**; Android remains the **sole HTTP client**. Android MUST NOT open an inbound TLS/HTTP listener, generate server certificates, or advertise a secondary discovery service.
- **Transport Security:** Every Phase 3 request reuses the established Protocol v1.0 pinned TLS channel (`TLS 1.3` on Android API 29+; `TLS 1.2` `ECDHE_ECDSA` + `AES-GCM` on API 26–28), per-pair `Authorization: Bearer <token>`, `HTTP/1.1`, no redirects, no proxies, and strict JSON validation (`"v": 1`, reject duplicate keys, 256 KiB JSON ceiling).
- **USB Independence:** macOS USB/MTP browsing and transfer remain completely independent of Wi-Fi Phase 3 routes. Both transports feed the unified macOS dual-pane browser UI.
- **Capability Advertisement (`GET /v1/info`):**
  - `GET /v1/info` retains `"v": 1`, `macId`, `name`, `pairId`, and MAY include `"capabilities": ["transfer_v1", "remote_fs_v1"]`.
  - Protocol v1.0 clients ignore unknown optional fields (`capabilities`). Clients MUST NOT call `/v1/fs/*` endpoints unless `"remote_fs_v1"` is advertised.

---

## 2. Authorized Folder Grants & Multi-Device Isolation

- **Explicit User Authorization Only:**
  - **macOS:** User selects folders via `NSOpenPanel` (security-scoped bookmarks). Never request Full Disk Access.
  - **Android:** User selects folders via SAF `ACTION_OPEN_DOCUMENT_TREE` with `takePersistableUriPermission`. Never request `MANAGE_EXTERNAL_STORAGE`.
- **Pair Scoping:** Every grant is bound to a specific `pairId` (or explicit per-pair ACL). Requests authenticated with a different `pairId` MUST receive `404 NOT_FOUND`.
- **Grant Object:**
  ```json
  {
    "grantId": "<UUIDv4>",
    "name": "Documents",
    "access": "read_only",
    "allowDelete": false,
    "createdAtEpochMs": 1765800000000
  }
  ```
- **Access & Delete Permissions:**
  - `"read_only"` (default): Permits `list`, `stat`, `thumbnail`, and `download`. Any `upload`, `mkdir`, `rename`, or `delete` MUST return `403 DENIED`.
  - `"read_write"` (explicit opt-in per grant): Additionally permits `upload`, `mkdir`, and `rename`.
  - `allowDelete` (boolean, default `false`): Separate owner-side permission required for `delete`. Even when `access == "read_write"`, `delete` MUST return `403 DENIED` unless `allowDelete == true`.
- **No Absolute Path Exposure:** Host filesystem paths (e.g. `/Users/...`, `/storage/emulated/0/...`) MUST NEVER appear in JSON payloads, headers, or error messages.

---

## 3. Path Security, Metadata, Search, and Pagination

### 3.1 Relative Path & Descendant Validation

- Directories and files inside a grant are addressed by `grantId` plus a normalized relative `path` (JSON array of strings for POST bodies, or URL-encoded `/`–separated query parameter `path=sub/file.txt` where `""` denotes the grant root).
- **Mandatory Validation:**
  - Maximum depth: **32** segments.
  - Reject empty segments, `.`, `..`, NUL bytes, backslashes `\`, control characters (`< 0x20`), or leading/trailing slashes.
  - **macOS:** Resolve symlinks (`resolvingSymlinksInPath()`) and enforce strict component-boundary descendant containment inside the grant root; reject any symlink escaping the grant root with `403 DENIED`.
  - **Android:** Traverse strictly via SAF `DocumentFile` / `DocumentsContract` tree children relative to the persisted tree URI; never construct raw `java.io.File` paths from user input. If a SAF folder contains ambiguous duplicate child display names matching a requested segment, reject with `409 CONFLICT` (`"Ambiguous duplicate entry name"`).

### 3.2 Directory Entry Metadata

```json
{
  "name": "report.pdf",
  "kind": "file",
  "sizeBytes": 1048576,
  "modifiedAtEpochMs": 1765800123000,
  "mimeType": "application/pdf",
  "canRead": true,
  "canWrite": false,
  "canDelete": false,
  "hasThumbnail": false
}
```

### 3.3 In-Directory Search & Cursor Pagination

- Query parameters on `list`:
  - `limit`: integer `1..500` (default `100`).
  - `query`: optional case-insensitive substring filter against entry `name` within the target directory (max length `128` characters).
  - `cursor`: optional opaque cursor bound to `(pairId, grantId, path, query)` with a **5-minute** expiration. Expired or mismatched cursors MUST return `410 EXPIRED` (or `400 INVALID_REQUEST` if malformed) so the client resets to page 1 cleanly.
- Response:
  ```json
  {
    "v": 1,
    "grantId": "<UUIDv4>",
    "path": ["Projects"],
    "entries": [],
    "nextCursor": null,
    "truncated": false
  }
  ```
- Entries SHOULD be sorted deterministically (directories first, then case-insensitive name).

---

## 4. Android → Mac Remote Browsing (`/v1/fs/mac/*`)

Android calls the macOS HTTPS server directly using `Authorization: Bearer <token>`:

| Method | Route | Purpose |
| --- | --- | --- |
| `GET` | `/v1/fs/mac/grants` | List Mac folders authorized for caller `pairId` |
| `GET` | `/v1/fs/mac/list` | Paginated directory listing (`grantId`, `path`, `query`, `cursor`, `limit`) |
| `GET` | `/v1/fs/mac/stat` | Single file/directory metadata (`grantId`, `path`) |
| `GET` | `/v1/fs/mac/thumbnail` | Bounded thumbnail (`grantId`, `path`, `maxSize` `64..512`, default `256`) |
| `GET` | `/v1/fs/mac/download` | Stream file (`application/octet-stream`, `Content-Length`, `X-DroidBridge-Sha256`) |
| `PUT` | `/v1/fs/mac/upload` | Upload file to `read_write` grant (`Content-Length`, `X-DroidBridge-Sha256`, `overwrite=fail\|rename`, optional `X-DroidBridge-Idempotency-Key`) |
| `POST` | `/v1/fs/mac/mkdir` | Create directory in `read_write` grant (`{ "v": 1, "grantId": "...", "path": [...], "idempotencyKey": "..." }`) |
| `POST` | `/v1/fs/mac/rename` | Rename file or directory in `read_write` grant (`{ "v": 1, "grantId": "...", "path": [...], "newName": "...", "expectedModifiedAtEpochMs": <opt>, "idempotencyKey": "..." }`) |
| `POST` | `/v1/fs/mac/delete` | Delete file or empty directory when `read_write` AND `allowDelete == true` (`{ "v": 1, "grantId": "...", "path": [...], "expectedModifiedAtEpochMs": <opt>, "idempotencyKey": "..." }`) |

---

## 5. Mac → Android Remote Browsing (`/v1/fs/android/*`)

macOS hosts a pair-scoped **Remote Browse Relay** queue (no inbound Android server):

1. **Grant Synchronization:**
   - Android publishes its currently authorized SAF grants for `pairId` via `PUT /v1/fs/android/grants` (`{ "v": 1, "grants": [...] }`).
   - Revoking or modifying a grant immediately triggers `PUT /v1/fs/android/grants` and aborts in-flight relay requests for that `grantId`.
2. **Bounded Command Polling:**
   - Maximum **16** queued relay commands per `pairId` (`429 RATE_LIMITED` if exceeded).
   - Android foreground-polls `GET /v1/fs/android/requests?waitMs=15000` (bounded `0..15000` ms).
   - Mac returns `{ "v": 1, "requests": [...] }` where each command includes `requestId` (UUIDv4), `op` (`"list"` | `"stat"` | `"thumbnail"` | `"download"` | `"upload"` | `"mkdir"` | `"rename"` | `"delete"`), `grantId`, `path`, optional `query`/`cursor`/`limit`/`maxSize`/`overwrite`/`newName`/`expectedModifiedAtEpochMs`/`idempotencyKey`, and `expiresAtEpochMs` (max TTL `30s`).
3. **Execution, Deduplication & Response:**
   - **Deduplication:** Android deduplicates relay commands by `requestId` and mutation `idempotencyKey` (bounded in-memory window) so repeated deliveries never re-execute destructive mutations.
   - **Metadata / Listing / Mutations:** Android executes strictly against its SAF tree and posts JSON to `POST /v1/fs/android/requests/{requestId}/response`.
   - **Thumbnails & Downloads:** Android streams via `PUT /v1/fs/android/requests/{requestId}/stream` (`<= 256 KiB` JPEG/PNG for thumbnails; `application/octet-stream` with `Content-Length` + `X-DroidBridge-Sha256` for downloads).
   - **Uploads:** Mac stages the stream for `requestId` (`read_write` grant required); Android downloads via `GET /v1/fs/android/requests/{requestId}/stream`, verifies `Content-Length` + `X-DroidBridge-Sha256` in private staging, publishes to SAF (`fail` or `rename`), and posts completion to `POST /v1/fs/android/requests/{requestId}/response`.
4. **Offline / Background Behavior:**
   - If Android does not respond within `15s` (metadata/mutation) or `30s` (stream start), macOS returns `503 UNAVAILABLE`.

---

## 6. Mutation Safety, Previews, Concurrency & Revocation Rules

- **No Recursive Deletion:** `delete` MUST reject non-empty directories with `409 CONFLICT` (`"Directory is not empty"`).
- **Stale-Item Protection:** When `expectedModifiedAtEpochMs` is provided on `rename` or `delete` and does not match the current target's `modifiedAtEpochMs`, reject with `409 INVALID_STATE`.
- **No Automatic Destructive Replay:** Clients MUST NOT automatically replay `delete`, `rename`, or `upload` after a post-request network timeout; surface a refresh/recovery action instead.
- **No Destructive Overwrite:** Uploads support `overwrite=fail` (default, `409 CONFLICT`) or `overwrite=rename` (keep-both). Local downloads support `fail`, `rename` (keep-both), or local skip/cancel.
- **Authorized File Previews:**
  - In-app file previews require explicit user confirmation for files `> 25 MiB` (`26,214,400` bytes).
  - Maximum staged preview size is `128 MiB` (`134,217,728` bytes); larger files require explicit download.
- **Shared Concurrency & Bounds:**
  - Bounded `64–256 KiB` buffers, `Int64` byte counters (`0`-byte and `> 4 GiB` supported), `60s` stream idle timeout.
  - Maximum **2** concurrent remote-fs streams per pair, sharing a Mac-wide **4** active stream budget with W2 transfers.
  - Thumbnails bounded to `maxSize` `64..512` px and `<= 256 KiB` (`413 LIMIT_EXCEEDED` / `415 UNSUPPORTED_MEDIA`).
- **Immediate Revocation:**
  - `DELETE /v1/pairing` immediately revokes all grants for that `pairId`.
  - Revoking a grant immediately rejects subsequent requests (`403 DENIED` / `404 NOT_FOUND`) and cancels active streams for that `grantId`.

---

## 7. Error Contract

Phase 3 uses the exact Protocol v1.0 error JSON envelope and HTTP status codes (`400`, `401`, `403`, `404`, `409`, `410`, `413`, `415`, `422`, `426`, `429`, `500`, `503`, `507`).
