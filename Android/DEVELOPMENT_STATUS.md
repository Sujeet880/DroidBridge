# DroidBridge — Android Development Status

- **Current Milestone:** Android Transfer Reliability & Storage Hardening (**Complete — Awaiting W1/W2 Interoperability**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`

## Hardened Transfer & Storage Capabilities

- **Streaming & Storage Safety (`StreamingEngine`, `ReceivingStorageManager`):** Enforces `maxBytes` during active streaming, path-segment boundary validation (`Path.startsWith(Path)`), symlink traversal rejection (`Files.isSymbolicLink`), atomic collision reservation without overwrites, incomplete destination rollback, `StatFs` staging + destination space checks, `MediaStoreDownloadsPublisher` (verifying `update` row count and rolling back pending entries on failure), `SafTreeDestinationPublisher` (user-authorized SAF tree publishing for API 26–28+), and `cleanupAbandonedStagingFiles` for `.recv-*.part` / `.prep-*.part`.
- **Session & History Reliability (`LocalTransferRepository`, `TransferHistoryStore`):** Rejects duplicate active transfer IDs (`DuplicateSessionException`), eliminates job-start/cancel races (`CoroutineStart.LAZY` inside `sessionLock`), holds the 2-batch slot until stream exit and cleanup both complete, guarantees exactly-once cleanup after stream exit, and deduplicates history records by ID.

## Automated & Emulator Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (31/31 unit tests passed, 0 lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (11/11 instrumentation tests, including `MediaStore` <API 29 guard, TLS 1.2, Keystore, NSD, receiving, Share intent). Interactive SAF picker grant remains NOT TESTED without manual UI interaction.
  - **API 29 (`DroidBridge_API29`):** **PASSED** (11/11 instrumentation tests, including real `MediaStore.Downloads` publish & cleanup, TLS 1.3).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (11/11 instrumentation tests, including real `MediaStore.Downloads` publish & cleanup, TLS 1.3).

## Remaining Blockers

- Physical Android–macOS W1 interoperability remains pending until the macOS W1 server is ready on `origin/dev/macos`.
- Live W2 endpoints and public Share Menu manifest registration remain gated on W1 physical acceptance.
