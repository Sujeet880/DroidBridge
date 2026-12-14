# DroidBridge macOS — M2-D: Advanced Transfer Experience & Finder Integration

- **Milestone:** M2-D — Centralized Transfer Queue, History & Android-to-Finder File Promises
- **Date:** 2026-12-14
- **Branch:** `dev/macos`
- **Bundle Identifier:** `com.droidbridge.macos` (`arm64`, ad-hoc signed)
- **Status:** **IMPLEMENTED & AUTOMATED-VERIFIED (PARTIAL — Interactive GUI Queue, Transfers Panel & External Finder Drop Verification PENDING User Execution)**

---

## 1. Implemented Architecture (`macOS/`)

1. **Centralized Transfer Queue & Persistence** ([TransferQueueService.swift](../DroidBridgeApp/Sources/DroidBridgeApp/TransferQueueService.swift), [AppViewModel.swift](../DroidBridgeApp/Sources/DroidBridgeApp/AppViewModel.swift))
   - Sequential execution across multiple queued batches through the single owning `USBMTPDeviceSession` (`Send Files`, `Save to Mac`, internal drag-and-drop, external Finder drop, and clipboard paste).
   - Tracks `pending`, `transferring`, `cancelling`, `completed`, `failed` (`canRetrySafely`), and `cancelled` states, with individual queued-item cancellation (`cancelPendingItem`), `Cancel All`, real per-file & batch progress, actual speed (`MiB/s`), and elapsed-gated ETA (`>= 0.8 s`).
   - **Retry & Overwrite Safety:** Ambiguous partial uploads (`bytesTransferred > 0` or mid-transfer IO failures) NEVER enable automatic or unsafe retry; clean collision failures allow explicit user retry only after validating active device session and enforcing `.fail` collision checks.
   - **Bounded Local History (`TransferHistoryStore`):** Stores max `100` recent metadata entries (filename, direction, device name, size, timestamp, outcome, optional downloaded local path — zero file contents or credentials) under `Application Support/DroidBridge/transfer_history.json`.

2. **Transfers Panel & Clean Browser Chrome** ([TransfersView.swift](../DroidBridgeApp/Sources/DroidBridgeApp/TransfersView.swift), [ContentView.swift](../DroidBridgeApp/Sources/DroidBridgeApp/ContentView.swift))
   - Top header **Transfers** button with active/queued count badge opens `TransfersPanelSheet` (Active, Queued, Recent History, `Retry`, `Show in Finder` via `NSWorkspace.shared.activateFileViewerSelecting`, per-entry remove, `Clear History`, and `Cancel All`).
   - Keeps primary Mac/Phone file panes clean while showing compact footer progress, ETA, and queue pill.

3. **Android → External Finder Integration (`NSFilePromiseProvider`)** ([FinderPromiseDragSupport.swift](../DroidBridgeApp/Sources/DroidBridgeApp/FinderPromiseDragSupport.swift))
   - Uses `RemoteFilePromiseProvider` (`NSFilePromiseProvider` + `RemoteFinderPromiseCoordinator` `NSDraggingSource`) and `RemotePromiseInteractionOverlay` for Phone rows/tiles.
   - Supports **single remote files**, **multiple selected remote files**, and **remote folders** (copy-only `.copy` mask, preserving Android sources).
   - Also embeds `UTType.droidBridgeRemoteBatch` so drops inside DroidBridge's Mac pane route directly through internal transfer queue without duplicating Finder file promises.
   - Validates active session before promise execution, enforces `.fail` collision protection, cleans up partial targets on failure/cancel, and records `"Phone → Finder"` history entries with `Show in Finder` support.

---

## 2. Verification Evidence

- **`./macOS/DroidBridgeCore/run_tests.sh`:** **PASS** (`10/10` tests passed in `0.006 s`).
- **`./macOS/DroidBridgeApp/run_tests.sh`:** **PASS** (`21/21` tests passed in `0.788 s` across 2 suites, adding 3 M2-D tests: multi-batch sequential queue & Cancel/Cancel All, bounded history persistence & partial-upload retry prohibition vs safe collision retry, and `NSFilePromiseProvider` file/folder lifecycle & overwrite protection).
- **`./macOS/DroidBridgeApp/build_app.sh`:** **PASS** (`Mach-O 64-bit executable arm64`, `Identifier=com.droidbridge.macos`, `Signature=adhoc`), launched (`Running instances: 1`).
- **Physical MTP Probe (`mtp-probe-cli probe` on `Infinix GT 20 Pro`, `VID=0e8d PID=2008`, USB debugging OFF):** **PASS** (`total=224.78 GiB`, `free=111.56 GiB`, `19` root folders, `2` root files, `Session state after close: closed`; existing M1-B/M2-B hardware benchmarks reused).
- **Interactive GUI Checks (`PENDING` User Execution):** Live multi-batch queuing, `Transfers` sheet inspection, dragging Phone files/folders onto Desktop/Finder, `Show in Finder`, SHA-256 verification of GUI-promised files, and Dark/Light screenshots remain pending manual execution (macOS Accessibility & Screen Recording TCC blocked for terminal).
