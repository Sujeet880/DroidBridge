# DroidBridge macOS — Phase 3: Remote Filesystem Access Validation

- **Milestone:** Phase 3 Remote Filesystem Access (`v1.1` R1–R3 Implemented; R4 Physical Acceptance Pending)
- **Branch:** `dev/macos`
- **Protocol Baseline:** [`Docs/PHASE_3_PROTOCOL.md`](../../Docs/PHASE_3_PROTOCOL.md) v1.1 (`f8e846b`, PR #2) & [`Shared/REMOTE_V1_1_FIXTURES.json`](../../Shared/REMOTE_V1_1_FIXTURES.json); [`Docs/PROTOCOL.md`](../../Docs/PROTOCOL.md) v1.0 (`9a1a93d`)
- **Android Counterpart (`origin/dev/android`):** `c5fef95` (`0.4.1`, `versionCode = 14`, R1–R3 implemented & installed on `Infinix X6871`)
- **Phase 3 Status:** **PARTIAL (R1–R3 Complete & `59/59` Automated Tests PASS; Physical R4 & Consolidated Phase 2/W4 Hardware Acceptance Pending)**

---

## 1. Implemented Architecture (`macOS/`)

1. **Protocol v1.1 Models & Capabilities (`RemoteFsProtocolModels.swift`, `WiFiProtocolModels.swift`):**
   - `GET /v1/info` advertises `"capabilities": ["transfer_v1", "remote_fs_v1"]` backward-compatibly.
   - Added exact v1.1 DTOs (`RemoteGrantDTO`, `RemoteListResponseDTO`, `RemoteStatResponseDTO`, `RemoteMkdirRequestDTO`, `RemoteRenameRequestDTO`, `RemoteDeleteRequestDTO`, `RemoteMutationResponseDTO`, `AndroidGrantsSyncRequestDTO`, `AndroidRemoteCommandDTO`, `AndroidRemoteRequestsResponseDTO`, `AndroidRemoteCommandResponseDTO`).
2. **Pair-Scoped Mac Grants & Path Security (`LocalFolderGrantStore.swift`):**
   - Security-scoped bookmark persistence (`read_only` default, opt-in `read_write`, separate `allowDelete: false` default).
   - Strict pair isolation (`404 NOT_FOUND`), depth `<= 32`, traversal/control-char rejection, and symlink-escape containment (`resolvingSymlinksInPath()`).
3. **Remote Filesystem Server & Android Relay (`RemoteFsCoordinator.swift`, `WiFiDiscoveryAndServer.swift`):**
   - **Android → Mac (`/v1/fs/mac/*`):** `GET /grants`, paginated/searchable `GET /list` (`limit` `1..500`, `query <= 128`, 5-min cursor TTL -> `410 EXPIRED`), `GET /stat`, bounded `GET /thumbnail` (`64..512` px JPEG `<= 256 KiB`, `415 UNSUPPORTED_MEDIA`), `GET /download` (`128 KiB` chunks + `X-DroidBridge-Sha256`), `read_write` `PUT /upload` (`overwrite=fail|rename`, SHA-256 + `.part` staging), `POST /mkdir`, `POST /rename` (`expectedModifiedAtEpochMs` `409 INVALID_STATE`), and `allowDelete`-gated non-recursive `POST /delete` (`409 CONFLICT` on non-empty dir), plus `DELETE /v1/pairing` immediate revocation.
   - **Mac → Android (`/v1/fs/android/*`):** `PUT /grants`, long-poll `GET /requests?waitMs=15000` (max `16` queued/pair `429`, `30s` TTL, `15s`/`30s` `503 UNAVAILABLE`), `POST /requests/{id}/response`, and binary streaming `PUT`/`GET /requests/{id}/stream`.
4. **Unified Wireless Dual-Pane Desktop UI (`WiFiRemoteDeviceSession.swift`, `WiFiManager.swift`, `AppViewModel.swift`, `ContentView.swift`, `SettingsView.swift`):**
   - Bridges `WiFiRemoteDeviceSession: DeviceSession` into the existing dual-pane browser (breadcrumbs, List/Grid, search/filter/sort, multi-select, thumbnails, Quick Look with `128 MiB` staged preview ceiling, drag-and-drop, clipboard, Finder promises, conflict dialog, queue/history, `mkdir`, `rename`, non-recursive `delete`, and `Get Info`).
   - Added per-device `Share Mac Folder…`, `Write`, `Delete`, and `Remove` controls in `SettingsView`.

---

## 2. Automated Verification vs Physical Hardware Status

- **`DroidBridgeCore` (`./macOS/DroidBridgeCore/run_tests.sh`):** **PASS** — `25/25` tests across `5` suites (`1.406 s`), including `LocalFolderGrantStoreTests` and `RemoteFsPhase3Tests`.
- **`DroidBridgeApp` (`./macOS/DroidBridgeApp/run_tests.sh`):** **PASS** — `34/34` tests across `2` suites (`2.156 s`), including `phase3AppViewModelRemoteBrowsingIntegration`.
- **Dev App Launch (`APP_VERSION=1.3.0-phase3-dev ./macOS/DroidBridgeApp/open_w1_dev.sh --rebuild`):** **PASS** — `1.3.0-phase3-dev` (`PID 97037`) built (`52.25 s`) and launched while preserving `/Applications/DroidBridge.app` (`1.0.2` Build `3`).
- **Physical Consolidated Phase 2 + Phase 3 Acceptance:** **NOT TESTED** — awaits single-session verification against `Infinix X6871` (`0.4.1` `c5fef95`) and both MacBooks before packaging the combined USB + Wi-Fi DMG.
