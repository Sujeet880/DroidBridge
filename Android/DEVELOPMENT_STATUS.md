# DroidBridge — Android Development Status

- **Current Milestone:** Phase 3 Remote Filesystem Access (`0.4.0`, `versionCode = 13` — **R1–R3 Implemented & Automated Tests Passing; Physical R4 & Mac Counterpart Interoperability Pending**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`) + `Docs/PHASE_3_PROTOCOL.md` v1.1 (`6bef54a`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`
- **W2 Refinement Checkpoint:** `7dc4118` (`0.2.2`, `versionCode = 9`)
- **W3 Share Menu Checkpoint:** `a8a23ab` (`0.3.0`, `versionCode = 10`)
- **W3 UX Refinement Checkpoint:** `070c564` (`0.3.1`, `versionCode = 11`)
- **Startup Hardening Checkpoint:** `11e4710` (`0.3.2`, `versionCode = 12`)

## Phase 3 Remote Filesystem Access (`0.4.0`, Protocol v1.1 R1–R3)

- **Capability Negotiation & Protocol v1.1 (`ProtocolV1Dtos.kt`, `ProtocolV1RemoteFsDtos.kt`, `RemotePathValidator.kt`, `RemoteFsJsonParser.kt`, `WifiDeviceRepository.kt`):** Added optional `capabilities` (`"remote_fs_v1"`) parsing on `GET /v1/info` with full v1.0 backward compatibility, strict relative-path validation (max depth `32`, traversal/control-char rejection), and strict duplicate-key-rejecting Phase 3 JSON parsers.
- **API Client & Browse Repository (`RemoteFsApiClient.kt`, `RemoteBrowseRepository.kt`):** Implemented pinned-TLS `/v1/fs/mac/*` (`grants`, paginated `list`, `stat`, `<= 256 KiB` `thumbnail` with LRU cache, `download`, `read_write`-gated `upload` & `mkdir`) and `/v1/fs/android/*` relay client methods, integrating downloads/uploads with `LocalTransferRepository`, `ReceivingStorageManager`, and `LocalFilePreparer`.
- **Android SAF Grants & Relay (`AndroidFolderGrantStore.kt`, `AndroidRemoteFsRelay.kt`, `WifiTransferCoordinator.kt`, `AppContainer.kt`):** Implemented per-`pairId` SAF `ACTION_OPEN_DOCUMENT_TREE` grant persistence (`read_only` default, toggleable `read_write`, immediate revocation, automatic cleanup on `DELETE /v1/pairing`), foreground relay polling, and SAF `DocumentsContract` command execution (`list`, `stat`, `thumbnail`, `download`, `upload`, `mkdir`) without any inbound Android server.
- **Production UI (`BrowseMacViewModel.kt`, `BrowseMacScreen.kt`, `HomeScreen.kt`, `SettingsScreen.kt`, `DroidBridgeNavGraph.kt`):** Wired `Browse Mac` from `HomeScreen` with breadcrumb navigation, grant badges, cached thumbnails, pagination (`Load More`), download, `read_write` upload/new folder, and `Shared Folders (for Mac)` management in `SettingsScreen`.

## Automated & Device Verification (`0.4.0`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`44` unit tests run, `0` failed, `0` skipped — includes `5` new `Phase3RemoteFsTest` suites; `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37 `Medium_Phone_API_37.0` / `emulator-5554`): **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Emulator (`emulator-5554`):** `0.4.0` (`versionCode = 13`) installed in place (`adb install -r` -> `Success`) and cold-launched (`Status: ok`, `TotalTime: 3470 ms`).
- **Exported APK:** `~/Desktop/DroidBridge-Phase3-Test-v0.4.0.apk` (`41M`, SHA-256 `669f70b223d6db245eae722617ac56ec789bd85d0d2c88ac0283b9e9f8369757`, `minSdkVersion = 26`, `targetSdkVersion = 36`, debug-signed).
- **Physical Phone Baseline (`0.3.2` on `Infinix X6871`):** Steady cold start `1070 ms`, W1 pairing/reconnect, bidirectional W2 transfers, and Gallery Share Menu verified.

## Remaining Blockers

- **Physical Phone Disconnected for `0.4.0`:** `1206931477134931` (`Infinix X6871`) was not attached over ADB when `0.4.0` completed; physical `adb install -r` of `v0.4.0` is pending reconnection.
- **macOS Phase 3 Counterpart & Physical R4 / W4 Acceptance:** End-to-end physical Phase 3 interoperability (`Browse Mac` and `Mac -> Android` relay) requires macOS R1–R3 implementation against `Docs/PHASE_3_PROTOCOL.md` v1.1, alongside physical W4 two-MacBook testing.
- **Phase 4 Background Receiving:** No approved Phase 4 specification is published in `Docs/` yet; deferred per roadmap without inventing shared contracts.
