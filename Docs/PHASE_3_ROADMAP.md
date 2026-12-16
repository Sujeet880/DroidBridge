# DroidBridge — Phase 3 Implementation Roadmap

- **Protocol Specification:** [PHASE_3_PROTOCOL.md](PHASE_3_PROTOCOL.md) (Protocol v1.1 — Approved & Finalized)
- **Interoperability Fixtures:** [REMOTE_V1_1_FIXTURES.json](../Shared/REMOTE_V1_1_FIXTURES.json)
- **Protocol v1.0 Baseline:** [PROTOCOL.md](PROTOCOL.md) (v1.0 — Approved)
- **Master Specification:** [MASTER_SPEC.md](MASTER_SPEC.md) (v1.0 — Approved)
- **Cost Objective:** Zero mandatory software, API, or cloud-service cost.

---

## Acceptance Prerequisites (Before Phase 3 Release)

1. **W2 & W3 Edge-Case Closure:** Complete remaining physical W2/W3 verification (multi-file Share Menu, Files-app share, cancellation, SHA-256 mismatch, collision, insufficient storage) on both platforms.
2. **W4 Multi-Mac Acceptance:** Complete physical interoperability with Android phone + MacBook Air + MacBook Pro on local Wi-Fi without internet access, plus macOS USB/MTP regression.
3. **Protocol Baseline:** Both teams implement strictly against [PHASE_3_PROTOCOL.md](PHASE_3_PROTOCOL.md) v1.1 and [REMOTE_V1_1_FIXTURES.json](../Shared/REMOTE_V1_1_FIXTURES.json) without modifying Protocol v1.0 behavior.

---

## Milestones & Acceptance Gates

### R1 — Authorized Folder Grants & Capability Negotiation

- **Scope:**
  - Advertise `"remote_fs_v1"` in `GET /v1/info` `capabilities`.
  - **macOS:** `NSOpenPanel` folder authorization, security-scoped bookmarks, per-pair grant store (`read_only` default, opt-in `read_write`, separate `allowDelete: false` default), revocation, and `/v1/fs/mac/grants`.
  - **Android:** `ACTION_OPEN_DOCUMENT_TREE` grant management per paired Mac (`read_only` default, opt-in `read_write`, separate `allowDelete: false` default), revocation, and `PUT /v1/fs/android/grants`.
- **Required Tests:**
  - Cross-pair grant isolation (`404 NOT_FOUND`).
  - Grant revocation immediately invalidates access (`403` / `404`) and `DELETE /v1/pairing` clears all grants for that `pairId`.
  - Protocol v1.0 backwards-compatibility check (v1.0 client ignores `capabilities`).

### R2 — Directory Browsing, Search, Pagination, Thumbnails & Previews

- **Scope:**
  - **Android → Mac:** `/v1/fs/mac/list` (with `query` search & cursor pagination), `/v1/fs/mac/stat`, `/v1/fs/mac/thumbnail`, breadcrumb UI, and bounded file previews (confirmation `> 25 MiB`, max `128 MiB`).
  - **Mac → Android:** `/v1/fs/android/requests` bounded relay queue (max 16) + `GET /v1/fs/android/requests` foreground poll + `POST /response` + `PUT /stream` thumbnails, unified into the macOS dual-pane browser UI.
- **Required Tests:**
  - Path traversal (`..`), symlink escape, depth `> 32`, ambiguous duplicate SAF child names (`409`), and NUL/control character rejection (`400` / `403`).
  - Cursor binding, expiry (`410 EXPIRED`), and search filtering.
  - Bounded thumbnail size (`<= 256 KiB`) and `415 UNSUPPORTED_MEDIA` on non-visual files.
  - Clean `503 UNAVAILABLE` handling when Android is offline/backgrounded.

### R3 — Remote Downloads, Authorized Uploads, Rename, Delete & Mkdir

- **Scope:**
  - Bidirectional file download/upload, `mkdir`, safe `rename` (with `expectedModifiedAtEpochMs` stale check), and `allowDelete`-gated `delete` (no recursive deletion of non-empty directories).
  - `Content-Length` + SHA-256 verification, staging `.part` cleanup, `"fail"` (`409 CONFLICT`) / `"rename"` collision policies, and mutation deduplication without destructive replay.
- **Required Tests:**
  - `0`-byte and `> 4 GiB` (`4294967297` bytes) remote-fs streaming.
  - SHA-256 mismatch (`422`) and mid-stream cancellation cleanup.
  - `read_only` grant rejects `upload`, `mkdir`, `rename`, and `delete` with `403 DENIED`.
  - `read_write` with `allowDelete=false` rejects `delete` with `403 DENIED`; non-empty directory `delete` returns `409 CONFLICT`.

### R4 — Cross-Platform Phase 3 Acceptance

- **Scope:**
  - Physical Android ↔ MacBook Air ↔ MacBook Pro dual-pane remote browsing, search, thumbnails, previews, downloads, authorized uploads, rename, confirmed delete, and grant revocation.
  - Confirm macOS USB/MTP browsing and Phase 2 W1–W3 transfers remain regression-free.

---

## Independent Team Authorization

- **Android (`dev/android`):** Authorized to implement R1–R3 independently within `Android/` against `Docs/PHASE_3_PROTOCOL.md` v1.1. Keep remote mutations disabled in production until protocol sync and security gates pass. Preserve `com.droidbridge.android`, `minSdk = 26`, and the approved charcoal/sage-green design system.
- **macOS (`dev/macos`):** Authorized to implement R1–R3 independently within `macOS/` alongside W2 closure, keeping USB/MTP transport independent of Wi-Fi Phase 3 routes and preserving the unified dual-pane UI.
- **Governance:** Neither team may modify the other platform's directory or alter `Docs/PHASE_3_PROTOCOL.md` without Master Control approval.
