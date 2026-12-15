# DroidBridge — Phase 3 Implementation Roadmap

- **Protocol Specification:** [PHASE_3_PROTOCOL.md](PHASE_3_PROTOCOL.md) (Protocol v1.1 — Approved)
- **Protocol v1.0 Baseline:** [PROTOCOL.md](PROTOCOL.md) (v1.0 — Approved)
- **Master Specification:** [MASTER_SPEC.md](MASTER_SPEC.md) (v1.0 — Approved)
- **Cost Objective:** Zero mandatory software, API, or cloud-service cost.

---

## Acceptance Prerequisites (Before Phase 3 Release)

1. **W2 & W3 Edge-Case Closure:** Complete remaining physical W2/W3 verification (multi-file Share Menu, Files-app share, cancellation, SHA-256 mismatch, filename collision, insufficient storage) on both platforms.
2. **W4 Multi-Mac Acceptance:** Complete physical interoperability with Android phone + MacBook Air + MacBook Pro on local Wi-Fi without internet access, plus macOS USB/MTP regression.
3. **Protocol Baseline:** Both teams implement strictly against [PHASE_3_PROTOCOL.md](PHASE_3_PROTOCOL.md) v1.1 without modifying Protocol v1.0 behavior.

---

## Milestones & Acceptance Gates

### R1 — Authorized Folder Grants & Capability Negotiation

- **Scope:**
  - Advertise `"remote_fs_v1"` in `GET /v1/info` `capabilities`.
  - **macOS:** `NSOpenPanel` folder authorization, security-scoped bookmarks, per-pair grant store (`read_only` default, opt-in `read_write`), revocation, and `/v1/fs/mac/grants`.
  - **Android:** `ACTION_OPEN_DOCUMENT_TREE` grant management per paired Mac (`read_only` default, opt-in `read_write`), revocation, and `PUT /v1/fs/android/grants`.
- **Required Tests:**
  - Cross-pair grant isolation (`404 NOT_FOUND`).
  - Grant revocation immediately invalidates access (`403` / `404`) and `DELETE /v1/pairing` clears all grants for that `pairId`.
  - Protocol v1.0 backwards-compatibility check (v1.0 client ignores `capabilities`).

### R2 — Directory Browsing, Pagination & Thumbnails

- **Scope:**
  - **Android → Mac:** `/v1/fs/mac/list`, `/v1/fs/mac/stat`, `/v1/fs/mac/thumbnail`, breadcrumb UI in Android `Browse Mac` screen.
  - **Mac → Android:** `/v1/fs/android/requests` relay queue + `GET /v1/fs/android/requests` foreground poll + `POST /response` + `PUT /stream` thumbnails, unified into the macOS dual-pane browser UI.
- **Required Tests:**
  - Path traversal (`..`), symlink escape, depth `> 32`, and NUL/control character rejection (`400` / `403`).
  - Pagination cursor correctness on `> 500` entries.
  - Bounded thumbnail size (`<= 256 KiB`) and `415 UNSUPPORTED_MEDIA` on non-visual files.
  - Clean `503 UNAVAILABLE` handling when Android is offline/backgrounded.

### R3 — Remote Downloads, Authorized Uploads & Directory Creation

- **Scope:**
  - Bidirectional file download/upload and `mkdir` strictly within granted folders (`read_only` blocks `upload`/`mkdir` with `403 DENIED`).
  - `Content-Length` + SHA-256 verification, staging `.part` cleanup, and `"fail"` (`409 CONFLICT`) / `"rename"` collision policies.
- **Required Tests:**
  - `0`-byte and `> 4 GiB` remote-fs streaming.
  - SHA-256 mismatch (`422`) and mid-stream cancellation cleanup.
  - `read_only` grant rejects `PUT` upload and `POST mkdir` with `403 DENIED`.

### R4 — Cross-Platform Phase 3 Acceptance

- **Scope:**
  - Physical Android ↔ MacBook Air ↔ MacBook Pro dual-pane remote browsing, thumbnails, downloads, authorized uploads, and grant revocation.
  - Confirm macOS USB/MTP browsing and Phase 2 W1–W3 transfers remain regression-free.

---

## Independent Team Authorization

- **Android (`dev/android`):** Authorized to begin R1–R3 implementation independently within `Android/` once W2/W3/W4 physical acceptance is closed (or in parallel on isolated branches/commits without breaking W1–W3). Preserve `com.droidbridge.android`, `minSdk = 26`, and the approved charcoal/sage-green design system.
- **macOS (`dev/macos`):** Authorized to begin R1–R3 implementation independently within `macOS/` alongside W2 closure, keeping USB/MTP transport independent of Wi-Fi Phase 3 routes and preserving the unified dual-pane UI.
- **Governance:** Neither team may modify the other platform's directory or alter `Docs/PHASE_3_PROTOCOL.md` without Master Control approval.
