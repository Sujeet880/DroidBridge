# DroidBridge — Feature Tracker

Tracks implementation status across **macOS** (`dev/macos`) and **Android** (`dev/android`) against [MASTER_SPEC.md](MASTER_SPEC.md).

Status legend: `Not Started` | `In Progress` | `Implemented (Unverified)` | `Verified`

## Phase 1 — USB Transfer and Android Foundation

### macOS (Phase 1)

| Feature | Status | Notes |
| --- | --- | --- |
| Native Swift & SwiftUI app shell | Not Started | |
| MTP USB file transfer engine | Not Started | No companion app or USB debugging required |
| Automatic USB device detection | Not Started | |
| Dual-pane Mac & Android file browser | Not Started | |
| Two-way file & folder transfer | Not Started | |
| Drag and drop | Not Started | |
| Copy and paste | Not Started | |
| Multiple file selection | Not Started | |
| Create folder, rename & delete (with confirmation) | Not Started | |
| Transfer progress, speed, cancellation & error handling | Not Started | |
| Light and dark mode | Not Started | |
| Transport abstraction for future Wi-Fi integration | Not Started | |
| Personal-use DMG distribution | Not Started | |

### Android (Phase 1)

| Feature | Status | Notes |
| --- | --- | --- |
| Native Kotlin, Jetpack Compose & Material 3 app shell | Not Started | |
| Application foundation & navigation | Not Started | |
| Device selection & trusted-device UI | Not Started | Mock states only in Phase 1 |
| File picker foundation | Not Started | |
| Send Files & Browse Mac entry points | Not Started | |
| Transfer History & Settings | Not Started | |
| Mock device & transfer states | Not Started | No live networking in Phase 1 |

## Phase 2 — Wi-Fi Transfer

| Feature | Platform | Status | Notes |
| --- | --- | --- | --- |
| Secure local-network communication | Both | Not Started | Blocked on approved `PROTOCOL.md` |
| Automatic device discovery | Both | Not Started | Blocked on approved `PROTOCOL.md` |
| QR-based secure pairing | Both | Not Started | Blocked on approved `PROTOCOL.md` |
| Trusted-device management | Both | Not Started | |
| Two-way Wi-Fi file transfer | Both | Not Started | |
| Android system Share Menu integration | Android | Not Started | |
| Mac drag/drop & copy/paste over Wi-Fi | macOS | Not Started | |
| Multi-MacBook support & independent sessions | Both | Not Started | |
| Unified macOS UI for USB and Wi-Fi | macOS | Not Started | |

## Phase 3 — Remote File Access

| Feature | Platform | Status | Notes |
| --- | --- | --- | --- |
| Android browse authorized MacBook folders | Both | Not Started | |
| MacBook browse authorized Android folders | Both | Not Started | |
| Switch between multiple trusted MacBooks | Android | Not Started | |
| Remote upload & download | Both | Not Started | |
| Folder-level permissions & confirmations | Both | Not Started | |

## Phase 4 — Final Polish

| Feature | Platform | Status | Notes |
| --- | --- | --- | --- |
| Background file receiving | Both | Not Started | |
| Automatic reconnect | Both | Not Started | |
| macOS menu bar integration | macOS | Not Started | |
| Transfer history persistence | Both | Not Started | |
| Large-file reliability | Both | Not Started | |
| Security & compatibility testing | Both | Not Started | |
| Final APK and DMG packaging | Both | Not Started | |
