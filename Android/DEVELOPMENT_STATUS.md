# DroidBridge — Android Development Status

- **Current Milestone:** Android Local Transfer Engine (**Complete — Awaiting W1/W2 Interoperability**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **W1 Compatibility Checkpoint:** `3e4dd303b17cd70b67ed269000a375826cc2878d`

## Completed Local Transfer Engine Components

- **Streaming Engine (`transfer/StreamingEngine.kt`):** Bounded `128 KiB` buffer, `Long` byte counters supporting `> 4 GiB` files, incremental SHA-256, coroutine cancellation, and monotonic-clock speed/ETA calculation.
- **Local File Preparation (`transfer/LocalFilePreparer.kt`):** SAF/ContentResolver URI preparation, unknown-length staging, and source-change detection.
- **Receiving & Storage (`transfer/ReceivingStorageManager.kt`):** `SafePathValidator` (depth `<= 32`, traversal/separator/null-byte rejection), `StatFs` storage checks, `.part` staging with cleanup on failure, exact length + SHA-256 verification before publishing, non-overwriting collision resolution, and `MediaStoreDownloadsPublisher` (API 29+) / `DirectoryDestinationPublisher`.
- **Session & History (`data/LocalTransferRepository.kt`, `data/history/TransferHistoryStore.kt`):** Enforces max 2 concurrent active batches, independent session `Job`s & cancellation, and persistent app-private transfer history without credentials.
- **Share Menu Preparation (`share/ShareIntentParser.kt`):** Safe `ACTION_SEND` / `ACTION_SEND_MULTIPLE` (`EXTRA_STREAM` + `ClipData`) parser (manifest `<intent-filter>` intentionally deferred until W3).

## Automated & Emulator Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (26/26 unit tests passed, including `4,294,967,297`-byte `> 4 GiB` streaming with real SHA-256, 0 lint errors).
- `./gradlew connectedDebugAndroidTest` (`emulator-5554`, API 37): **PASSED** (10/10 instrumentation tests passed, covering Keystore, NSD, TLS, receiving storage, Share intent parsing, and missing-URI staging cleanup).

## Remaining Blockers

- Physical Android–macOS W1 interoperability remains pending until the macOS W1 server is available on `origin/dev/macos`.
- Live W2 HTTP endpoints and W3 public Share Menu manifest registration remain gated on W1 physical acceptance.
