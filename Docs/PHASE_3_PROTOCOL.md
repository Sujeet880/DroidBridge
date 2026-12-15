# DroidBridge — Phase 3 Remote Filesystem Access Protocol

- **Protocol Version:** 1.1 (Backward-Compatible Extension to [PROTOCOL.md](PROTOCOL.md) v1.0)
- **Status:** APPROVED FOR IMPLEMENTATION
- **Approved Date:** 2026-12-15
- **Authority:** Master Control

---

## 1. Backward Compatibility & Transport Preservation

- **Protocol v1.0 Compatibility:** All Protocol v1.0 pairing, discovery, transfer, and error contracts (`"v": 1`) remain unchanged and mandatory.
- **Zero Inbound Android Server:** macOS remains the **sole HTTPS server**; Android remains the **sole HTTP client**. Android MUST NOT open an inbound TLS/HTTP listener, generate server certificates, or advertise a secondary discovery service.
- **Transport Security:** Every Phase 3 request reuses the established Protocol v1.0 pinned TLS channel (`TLS 1.3` on Android API 29+; `TLS 1.2` `ECDHE_ECDSA` + `AES-GCM` on API 26–28), per-pair `Authorization: Bearer <token>`, `HTTP/1.1`, no redirects, no proxies, and strict JSON validation (`"v": 1`, reject duplicate keys).
- **USB Independence:** macOS USB/MTP browsing and transfer remain completely independent of Wi-Fi Phase 3 routes. Both transports feed the unified macOS dual-pane browser UI.
- **Capability Advertisement (`GET /v1/info`):**
  - `GET /v1/info` retains `"v": 1`, `macId`, `name`, `pairId`, and MAY include an optional array:
    ```json
    {
      "v": 1,
      "macId": "<UUID>",
      "name": "<name>",
      "pairId": "<UUID>",
      "capabilities": ["transfer_v1", "remote_fs_v1"]
    }
    ```
  - Protocol v1.0 clients ignore unknown optional fields (`capabilities`). Clients MUST NOT call `/v1/fs/*` endpoints unless `"remote_fs_v1"` is advertised (or handle `404`/`501` gracefully as unsupported).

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
    "createdAtEpochMs": 1765800000000
  }
  ```
- **Access Levels:**
  - `"read_only"` (default): Permits `list`, `stat`, `thumbnail`, and `download`. Any `upload` or `mkdir` MUST return `403 DENIED`.
  - `"read_write"` (explicit opt-in per grant): Additionally permits `upload` and `mkdir`.
- **No Absolute Path Exposure:** Host filesystem paths (e.g. `/Users/...`, `/storage/emulated/0/...`) MUST NEVER appear in JSON payloads, headers, or error messages.

---

## 3. Path Security, Metadata, and Pagination

### 3.1 Relative Path Addressing

- Directories and files inside a grant are addressed by `grantId` plus a normalized relative `path` (JSON array of strings for POST bodies, or URL-encoded `/`–separated relative path query parameter `path=sub/file.txt` where empty `""` denotes the grant root).
- **Mandatory Validation:**
  - Maximum depth: **32** segments.
  - Reject empty segments, `.`, `..`, NUL bytes, backslashes `\`, control characters, or leading/trailing slashes.
  - **macOS:** Resolve symlinks (`resolvingSymlinksInPath()`) and enforce strict component-boundary containment inside the grant root; reject any symlink escaping the grant root with `403 DENIED`.
  - **Android:** Traverse strictly via SAF `DocumentFile` tree children relative to the persisted tree URI; never construct raw `java.io.File` paths from user input.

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
  "hasThumbnail": false
}
```

- `kind`: `"file"` or `"directory"`.
- `sizeBytes`: Nonnegative signed 64-bit integer (`0` for directories and `0`-byte files).
- `mimeType`: Nullable string.

### 3.3 Pagination

- Query parameters: `limit` (integer, default `100`, max `500`) and optional opaque `cursor` (string).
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
| `GET` | `/v1/fs/mac/list` | Paginated directory listing (`grantId`, `path`, `cursor`, `limit`) |
| `GET` | `/v1/fs/mac/stat` | Single file/directory metadata (`grantId`, `path`) |
| `GET` | `/v1/fs/mac/thumbnail` | Bounded thumbnail (`grantId`, `path`, `maxSize` `64`–`512`, default `256`) |
| `GET` | `/v1/fs/mac/download` | Stream file (`application/octet-stream`, `Content-Length`, `X-DroidBridge-Sha256`) |
| `PUT` | `/v1/fs/mac/upload` | Upload file to `read_write` grant (`Content-Length`, `X-DroidBridge-Sha256`, `overwrite=fail\|rename`) |
| `POST` | `/v1/fs/mac/mkdir` | Create directory in `read_write` grant (`{ "v": 1, "grantId": "...", "path": [...] }`) |

---

## 5. Mac → Android Remote Browsing (`/v1/fs/android/*`)

To allow macOS to browse authorized Android storage **without** running an inbound HTTPS server on Android, macOS hosts a pair-scoped **Remote Browse Relay** queue:

1. **Grant Synchronization:**
   - Android publishes its currently authorized SAF grants for the connected `pairId` via `PUT /v1/fs/android/grants` (`{ "v": 1, "grants": [...] }`).
   - Revoking a grant on Android immediately triggers `PUT /v1/fs/android/grants` (removing the `grantId`) and aborts any in-flight relay requests for that `grantId`.
2. **Command Polling (Foreground / Active Session):**
   - While Android is foregrounded (or an active remote-browse session is enabled), Android polls `GET /v1/fs/android/requests?waitMs=15000` (bounded long-poll up to `15s`, or `2s` fallback) for pending Mac browse commands scoped to `pairId`.
   - Mac returns `{ "v": 1, "requests": [...] }` where each command has `requestId` (UUIDv4), `op` (`"list"` | `"stat"` | `"thumbnail"` | `"download"` | `"upload"` | `"mkdir"`), `grantId`, `path`, optional `cursor`/`limit`/`maxSize`/`overwrite`, and `expiresAtEpochMs` (max TTL `30s`).
3. **Command Execution & Response:**
   - **Metadata / Listing / Mkdir:** Android validates `grantId` and `path` against its persisted SAF tree, executes locally, and posts JSON to `POST /v1/fs/android/requests/{requestId}/response`.
   - **Thumbnail:** Android generates a bounded thumbnail (`<= 256 KiB`, `image/jpeg` or `image/png`) and uploads it to `PUT /v1/fs/android/requests/{requestId}/stream` with `Content-Type` and `Content-Length`.
   - **Mac Downloading from Android (`op = "download"`):** Android streams the SAF file via `PUT /v1/fs/android/requests/{requestId}/stream` (`application/octet-stream`, exact `Content-Length`, `X-DroidBridge-Sha256`). Mac verifies length and SHA-256 before publishing locally.
   - **Mac Uploading to Android (`op = "upload"`):** Mac stages the file for `requestId` (`read_write` grant required on Android); Android downloads via `GET /v1/fs/android/requests/{requestId}/stream`, verifies `Content-Length` and `X-DroidBridge-Sha256` in private staging, publishes to the authorized SAF tree (`fail` or `rename` collision policy), and reports completion to `POST /v1/fs/android/requests/{requestId}/response`.
4. **Offline / Background Behavior:**
   - If Android is backgrounded, disconnected, or does not answer within the request timeout (`15s` for metadata, `30s` for stream start), macOS cleanly surfaces `503 UNAVAILABLE` ("Android device is offline or not in foreground").

---

## 6. Streaming, Thumbnails, Overwrite & Revocation Rules

- **Streaming Bounds:** Bounded `64–256 KiB` buffers, `Int64` byte counters (`0`-byte and `> 4 GiB` files supported), `60s` stream idle timeout, maximum **2** concurrent remote-fs streams per pair (independent of W2 batch transfers).
- **Integrity:** Downloads and uploads MUST verify exact `Content-Length` and lowercase hex `SHA-256` (`X-DroidBridge-Sha256` header or trailer/receipt) before finalization; mismatches fail with `422 INTEGRITY_MISMATCH` and delete staged `.part` files.
- **No Silent Overwrite:** Default `overwrite` policy is `"fail"` (`409 CONFLICT` if target exists). `"rename"` generates a safe non-colliding sibling name.
- **Thumbnails:** Bounded to `maxSize` `64`–`512` px and `256 KiB` maximum response size. Non-visual files return `415 UNSUPPORTED_MEDIA`.
- **Revocation:**
  - `DELETE /v1/pairing` immediately invalidates all macOS and Android grants for that `pairId`.
  - Revoking a single grant immediately rejects subsequent requests for that `grantId` (`403 DENIED` or `404 NOT_FOUND`) and cancels active streams using that `grantId`.

---

## 7. Error Contract

Phase 3 uses the exact Protocol v1.0 error JSON envelope and HTTP status codes (`400`, `401`, `403`, `404`, `409`, `410`, `413`, `415`, `422`, `426`, `429`, `500`, `503`, `507`).
