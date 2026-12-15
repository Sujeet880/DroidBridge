# DroidBridge macOS — Phase 3: Remote Filesystem Access Validation

- **Milestone:** Phase 3 Remote Filesystem Access (`v1.1` R1–R3 Implemented; R4 Physical Acceptance Pending)
- **Branch:** `dev/macos`
- **Protocol Baseline:** [`Docs/PHASE_3_PROTOCOL.md`](../../Docs/PHASE_3_PROTOCOL.md) v1.1 (`f8e846b`, PR #2) & [`Shared/REMOTE_V1_1_FIXTURES.json`](../../Shared/REMOTE_V1_1_FIXTURES.json); [`Docs/PROTOCOL.md`](../../Docs/PROTOCOL.md) v1.0 (`9a1a93d`)
- **Android Counterpart (`origin/dev/android`):** `b16d14f` (`0.4.2`, `versionCode = 15`, adds `RemoteFsSecurityGate.kt` with `REMOTE_MUTATIONS_ENABLED = false`, cursor binding/TTL, active relay cancellation on revoke, and `63/63` automated tests passing)
- **Phase 3 Status:** **PARTIAL (R1–R3 Complete, Security Gate & `60/60` Automated Tests PASS; Physical R4 & Consolidated Phase 2/W4 Hardware Acceptance Pending)**

---

## 1. Implemented Architecture (`macOS/`)

1. **Protocol v1.1 Models & Capabilities (`RemoteFsProtocolModels.swift`, `WiFiProtocolModels.swift`):**
   - `GET /v1/info` advertises `"capabilities": ["transfer_v1", "remote_fs_v1"]` backward-compatibly.
   - Added exact v1.1 DTOs (`RemoteGrantDTO`, `RemoteListResponseDTO`, `RemoteStatResponseDTO`, `RemoteMkdirRequestDTO`, `RemoteRenameRequestDTO`, `RemoteDeleteRequestDTO`, `RemoteMutationResponseDTO`, `AndroidGrantsSyncRequestDTO`, `AndroidRemoteCommandDTO`, `AndroidRemoteRequestsResponseDTO`, `AndroidRemoteCommandResponseDTO`).
2. **Pair-Scoped Mac Grants & Path Security (`LocalFolderGrantStore.swift`):**
   - Security-scoped bookmark persistence (`read_only` default, opt-in `read_write`, separate `allowDelete: false` default).
   - Strict pair isolation (`404 NOT_FOUND`), depth `<= 32`, traversal/control-char rejection, and symlink-escape containment (`resolvingSymlinksInPath()`).
3. **Remote Filesystem Server & Android Relay (`RemoteFsCoordinator.swift`, `WiFiDiscoveryAndServer.swift`):**
   - **Android → Mac (`/v1/fs/mac/*`):** `GET /grants`, paginated/searchable `GET /list` (`limit` `1..500`, `query <= 128`, 5-min cursor TTL -> `410 EXPIRED`), `GET /stat`, bounded `GET /thumbnail` (`64..512` px JPEG `<= 256 KiB`, `415 UNSUPPORTED_MEDIA`), `GET /download` (`128 KiB` chunks + `X-DroidBridge-Sha256`), `read_write` `PUT /upload` (`overwrite=fail|rename`, SHA-256 + `.part` staging), `POST /mkdir`, `POST /rename` (`expectedModifiedAtEpochMs` `409 INVALID_STATE`), and `allowDelete`-gated non-recursive `POST /delete` (`409 CONFLICT` on non-empty dir), plus `DELETE /v1/pairing` immediate revocation and `RemoteFsCoordinator.productionMutationsEnabled` (`false` in Release, `true` in Debug) gating all remote mutations (`403 DENIED`) until physical security acceptance passes.
   - **Mac → Android (`/v1/fs/android/*`):** `PUT /grants`, long-poll `GET /requests?waitMs=15000` (max `16` queued/pair `429`, `30s` TTL, `15s`/`30s` `503 UNAVAILABLE`), `POST /requests/{id}/response`, and binary streaming `PUT`/`GET /requests/{id}/stream`.
4. **Unified Wireless Dual-Pane Desktop UI (`WiFiRemoteDeviceSession.swift`, `WiFiManager.swift`, `AppViewModel.swift`, `ContentView.swift`, `SettingsView.swift`):**
   - Bridges `WiFiRemoteDeviceSession: DeviceSession` into the existing dual-pane browser (breadcrumbs, List/Grid, search/filter/sort, multi-select, thumbnails, Quick Look with `128 MiB` staged preview ceiling, drag-and-drop, clipboard, Finder promises, conflict dialog, queue/history, `mkdir`, `rename`, non-recursive `delete`, and `Get Info`).
   - Added per-device `Share Mac Folder…`, `Write`, `Delete`, and `Remove` controls in `SettingsView`.

---

## 2. Automated Verification vs Physical Hardware Status

- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** — `26/26` tests across `5` suites (`1.383 s`), including `LocalFolderGrantStoreTests` and `RemoteFsPhase3Tests` (`Shared/REMOTE_V1_1_FIXTURES.json` + `mutationsEnabled: false` `403` security gate).
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** — `34/34` tests across `2` suites (`2.418 s`), including `phase3AppViewModelRemoteBrowsingIntegration`.
- **Dev App Launch (`APP_VERSION=1.3.0-phase3-dev ./macOS/DroidBridgeApp/open_w1_dev.sh --rebuild`):** **PASS** — `1.3.0-phase3-dev` (`PID 1818`) built (`67.60 s`) and launched while preserving `/Applications/DroidBridge.app` (`1.0.2` Build `3`).
- **Physical Consolidated Phase 2 + Phase 3 Acceptance:** **NOT TESTED** — awaits single-session verification against `Infinix X6871` (`0.4.2` `b16d14f`) and both MacBooks before packaging the combined USB + Wi-Fi DMG:
  - Bidirectional Wi-Fi transfers + SHA-256 (`0`-byte, nested folders, `>4 GiB`), Finder/internal drag & drop, clipboard, Android Share Menu, duplicate conflicts, cancel/disconnect recovery, and USB/MTP regression (debugging OFF).
  - Bidirectional remote browsing (`R4`): `read_only`, `read_write`, `allowDelete` non-recursive delete, cross-pair isolation, symlink containment, grant revocation, thumbnails/Quick Look/pagination, offline LAN, and simultaneous Air/Pro sessions.
- **Phase 4 Preparation:** Safe local `WiFiNotificationCoordinator.swift` added inside `macOS/DroidBridgeApp/` (bundle-guarded `UNUserNotificationCenter` notification for background incoming offers); Phase 4 protocol implementation blocked pending a Master-approved specification in `Docs/`.
