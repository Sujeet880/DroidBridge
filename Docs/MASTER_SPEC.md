# DroidBridge — Master Specification

- **Specification Version:** 1.0
- **Status:** Approved
- **Last Updated:** 2026-12-13

## Overview

DroidBridge is a native Android-to-macOS file-sharing ecosystem with zero additional mandatory cost. It is developed in a shared GitHub monorepo by two platform-specific agents:

- **macOS:** Native Swift and SwiftUI application (`macOS/`).
- **Android:** Native Kotlin and Jetpack Compose application (`Android/`).

---

## Phase 1 — USB Transfer and Android Foundation

### macOS

- Native Swift and SwiftUI application.
- USB file transfer through MTP.
- No Android companion application required for USB.
- No USB debugging required.
- Automatic device detection.
- Dual-pane Mac and Android file browser.
- Two-way file and folder transfer.
- Drag and drop.
- Copy and paste.
- Multiple file selection.
- Create folder, rename and delete with confirmation.
- Transfer progress, speed, cancellation and error handling.
- Light and dark mode.
- Personal-use DMG distribution.
- Transfer engine architecture that supports future Wi-Fi integration.

### Android

- Native Kotlin and Jetpack Compose application.
- Material 3.
- Application foundation and navigation.
- Device selection and trusted-device UI.
- File picker foundation.
- Send Files and Browse Mac entry points.
- Transfer History and Settings.
- Mock device and transfer states.
- No actual networking implementation during Phase 1.

---

## Phase 2 — Wi-Fi Transfer

- Secure local-network communication.
- Automatic device discovery.
- QR-based secure pairing.
- Trusted-device management.
- Two-way file transfer.
- Android system Share Menu integration.
- Mac drag and drop and copy/paste.
- Support multiple MacBooks from one Android phone.
- Independent device identities and transfer sessions.
- Authenticated and encrypted communication.
- Same macOS application UI for USB and Wi-Fi.

---

## Phase 3 — Remote File Access

- Android can browse authorized MacBook folders.
- MacBook can browse authorized Android folders.
- Switch between multiple trusted MacBooks.
- Upload and download files.
- Folder-level permissions.
- Remote file operations with appropriate authorization and confirmation.

---

## Phase 4 — Final Polish

- Background file receiving.
- Automatic reconnect.
- macOS menu bar integration.
- Transfer history.
- Large-file reliability.
- Security testing.
- Compatibility testing.
- Final APK and DMG packaging.

---

## Project Constraints

- No paid APIs.
- No mandatory cloud server.
- No external database server.
- No mandatory user account or login.
- Offline-first operation.
- No third-party file-sharing application required.
- Free open-source dependencies are allowed, subject to license review.
- No Mac-to-Mac transfer in the initial scope.
- No Bluetooth transfer in the initial scope.
- No unnecessary permissions.
- Stable application identifiers and update compatibility.
- Never claim untested functionality is working.
