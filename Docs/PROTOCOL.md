# DroidBridge — Shared Protocol Governance

- **Protocol Version:** 0.0
- **Status:** DRAFT — NOT APPROVED FOR IMPLEMENTATION

> **Governance Notice:** Do not independently finalize or implement networking endpoints, ports, encryption schemes, message formats, or pairing mechanisms. The final protocol must be approved through Master Control before either platform implements networking.

## Purpose

This document defines the required protocol capabilities for DroidBridge Wi-Fi transfer (Phase 2) and Remote File Access (Phase 3). No platform agent may implement live networking until this specification reaches an approved version via Master Control.

## Required Protocol Areas (Pending Specification & Approval)

1. **Device Discovery**
   - Local-network automatic discovery mechanism without mandatory cloud or external servers.
   - Advertising and resolving device capabilities and protocol version compatibility.

2. **Pairing**
   - QR-based secure pairing flow initiated between Android and macOS.
   - Support for pairing one Android device with multiple MacBooks independently.

3. **Authentication**
   - Mutual verification of trusted devices prior to session establishment.
   - Revocation and removal of trusted devices.

4. **Encryption**
   - Authenticated and encrypted transport for all control messages, metadata, file payloads, and remote folder access.

5. **Device Identity**
   - Independent, persistent device identities per device and per pairing relationship.
   - Stable identifiers across app updates.

6. **File Metadata**
   - Representation of file and folder names, sizes, timestamps, MIME/types, relative paths, and batch manifests.

7. **Streaming**
   - Chunked/streamed two-way file and folder transfer supporting large files, progress reporting, and speed calculation.

8. **Transfer Cancellation**
   - Clean mid-transfer cancellation initiated by either sender or receiver, releasing resources and cleaning up partial state.

9. **Error Handling**
   - Structured error reporting for network drops, permission denials, storage exhaustion, and protocol mismatches.

10. **Integrity Verification**
    - End-to-end verification ensuring transferred files match source payloads before marking transfers complete.

11. **Remote Folder Access**
    - Authorized folder listing, upload, download, and remote file operations scoped to explicitly permitted folders.
    - Explicit authorization and confirmation for destructive or privileged operations.
