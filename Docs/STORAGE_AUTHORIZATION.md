# DroidBridge — Storage Authorization & Security Specification

**Applies to:** Phase 3 (`Docs/PHASE_3_PROTOCOL.md`) and Phase 4 (`Docs/PHASE_4_PROTOCOL.md`).

---

## 1. Storage Access Modes

| Mode | Wire `scope` | API Level | Mechanism |
| --- | --- | --- | --- |
| Selected Folders (Default) | `selected_folder` | API 26+ | User-authorized SAF `ACTION_OPEN_DOCUMENT_TREE` |
| Full Shared Storage (Optional) | `shared_storage` | API 30+ | Explicit user opt-in via `MANAGE_EXTERNAL_STORAGE` in system Settings (`Environment.isExternalStorageManager()`) |

- Absent `scope` in `PUT /v1/fs/android/grants` defaults to `selected_folder`.
- OS permission alone **never** grants remote access; explicit per-pair authorization is mandatory.
- API 26–29 retains SAF `selected_folder` fallback.
- Standard SAF distribution builds omit `MANAGE_EXTERNAL_STORAGE`; Google Play distribution requires Play All Files Access policy declaration or standard SAF-only build flavor (`standard` vs `sideload` personal-use build).

---

## 2. Mandatory Exclusions & Containment

Full Shared Storage (`shared_storage`) and SAF (`selected_folder`) must strictly exclude and reject:
- `Android/data`
- `Android/obb`
- App-private internal/external storage directories
- Protected system directories (`/system`, `/proc`, `/sys`, `/dev`, `/data`)
- Credentials, keystores, and hidden dotfile secrets where restricted
- Symlinks and special files (FIFO, sockets, device nodes)
- Path traversal (`..`), canonical path escapes outside the authorized root, and ambiguous duplicate names.

---

## 3. Permission Granularity & Mutation Security Gates

- **Read-only by default:** New grants default to `access = "read_only"`, `allowDelete = false`.
- **Separate write & delete authorization:** `allowDelete` requires explicit owner-side opt-in and never allows grant-root deletion or recursive deletion of non-empty directories.
- **Mutation safety:** Mandatory idempotency keys (`clientRequestId`), exclusive safe creation, verified temp staging, no destructive overwrite, no automatic destructive replay after uncertain outcomes, stale-target protection, and immediate cancellation + cache purge on grant or pair revocation.
- Production remote mutations remain disabled (`RemoteFsSecurityGate`) until both platforms satisfy all security acceptance gates.
