# DroidBridge — Android Development Status

- **Current Milestone:** Android Transfer UX & Local Workflow (**Complete — Awaiting W1/W2 Interoperability**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`

## Implemented Transfer UX & Local Workflow

- **Outgoing File Selection (`SendFilesScreen`, `SendFilesViewModel`):** Native single/multiple SAF picker, file names, individual sizes, total batch size (`Total: <size>`), individual file removal, `Clear All`, selected destination MacBook display, and safe readability checks (`openInputStream`) for unavailable/expired URIs.
- **Incoming Transfer Offer (`IncomingTransferOfferCard`, `SafDestinationHelper`, `SettingsRepository`):** Reusable incoming offer UI with sender name, file list, total size, MediaStore destination on API 29+ or persisted user-authorized SAF tree selection on API 26–28+ (`safDestinationTreeUri`), explicit `Accept`/`Reject` actions, and no automatic acceptance.
- **Transfer Activity (`TransferProgressCard`, `ActiveTransfer`, `LocalTransferRepository`):** Independent transfer cards supporting `PREPARING`, `IN_PROGRESS`, `CANCELLING`, `COMPLETED`, `FAILED`, and `CANCELLED` states, real progress/bytes/speed/ETA, independent cancellation, and partial-batch `errorDetail` reporting.
- **Persistent History (`HistoryScreen`, `HistoryRow`, `TransferHistoryStore`):** Persisted `destinationUri` and `errorDetail`, direction/device/filename/size/timestamp/result display, `Open` action restricted to valid authorized `content://` URIs on completed received files, empty state, and confirmed `Clear` history dialog that does not delete device files.

## Automated & Emulator Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (31/31 unit tests passed, 0 failed, 0 skipped; 0 lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 26 (`DroidBridge_API26`):** **PASSED** (15/15 instrumentation tests passed + interactive SAF QA via `SafQaInteractiveTest` verified `DocumentsUI` folder grant, `am force-stop` persistence, nested `DroidBridgeNested/saf_qa.txt` publish with verified `"abc"` content, and picker cancellation).
  - **API 29 (`DroidBridge_API29`):** **PASSED** (16/16 instrumentation tests passed, including `AndroidTransferUxTest`, `MediaStore.Downloads` publish & cleanup, TLS 1.3).
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (16/16 instrumentation tests passed, including `AndroidTransferUxTest`, `MediaStore.Downloads` publish & cleanup, TLS 1.3).

## Remaining Blockers

- Physical Android–macOS W1 interoperability remains pending until the macOS W1 server is ready on `origin/dev/macos`.
- Live W2 endpoints and public Share Menu manifest registration remain gated on W1 physical acceptance.
- Unresolved protocol/interoperability verification items remain subject to physical Android–macOS acceptance testing.
