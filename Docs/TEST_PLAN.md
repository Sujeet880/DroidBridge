# DroidBridge — Test Plan

## Verification Policy

- Never claim untested functionality is working.
- Perform physical-device testing before marking features as verified.
- Record test environment details (macOS version, Android version, device model, connection type) when verifying milestones.

## Phase 1 — USB Transfer and Android Foundation

### macOS Verification Scope

- Automatic detection of physical Android device over USB (MTP) without USB debugging or companion app.
- Dual-pane browsing of Mac and Android directories.
- Two-way single-file, multi-file, and folder transfers.
- Drag-and-drop and copy/paste workflows.
- Create folder, rename, and delete with confirmation dialogs.
- Transfer progress, speed readout, mid-transfer cancellation, and disconnect/error handling.
- Light and dark mode visual verification.
- Personal-use DMG packaging and launch check.

### Android Verification Scope

- App launch and Material 3 navigation across Send Files, Browse Mac, Device Selection / Trusted Devices, Transfer History, and Settings.
- File picker foundation on physical Android hardware.
- Mock device and transfer state transitions without live networking.

## Phase 2 — Wi-Fi Transfer

- Local-network discovery between Android and macOS.
- QR-based pairing and trusted-device persistence.
- Multi-MacBook pairing and independent session handling.
- Two-way file transfer, Android Share Menu integration, and macOS drag/drop + copy/paste.
- Encryption and authentication verification.

## Phase 3 — Remote File Access

- Authorized folder browsing in both directions.
- Folder-level permission enforcement and unauthorized access rejection.
- Remote upload, download, and confirmed file operations.

## Phase 4 — Final Polish

- Large-file transfer reliability and integrity verification.
- Background receiving and automatic reconnect.
- macOS menu bar integration.
- Security testing, compatibility testing, and final APK/DMG release verification.
