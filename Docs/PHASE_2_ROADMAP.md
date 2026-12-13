# DroidBridge — Phase 2 Implementation Roadmap

- **Protocol Baseline:** [PROTOCOL.md](PROTOCOL.md) (v1.0 — Approved)
- **Master Specification:** [MASTER_SPEC.md](MASTER_SPEC.md) (v1.0 — Approved)
- **Cost Objective:** Zero mandatory software, API, or cloud-service cost.

---

## Milestones & Acceptance Gates

### W1 — Discovery and Secure Pairing

- **Scope:**
  - DNS-SD discovery (`_droidbridge._tcp.local.`), SRV/address resolution (IPv4 + IPv6 link-local scope), and QR/manual endpoint fallback.
  - TLS server (macOS) and pinned TLS client (Android: TLS 1.3 on API 29+, TLS 1.2 ECDHE_ECDSA + AES-GCM on API 26–28).
  - Persistent UUIDv4 device identities, ECDSA P-256 Mac certificate + SPKI pinning, `POST /v1/pair`, persistent pair trust & bearer credentials, `GET /v1/info`, `DELETE /v1/pairing`, and multi-MacBook trust management.
- **Required Tests:**
  - Wrong SPKI pin rejection.
  - Expired (120s) and reused invitation rejection.
  - Unknown and revoked bearer credential rejection (`401`).
  - Denied user approval (`403`) and approval timeout (60s).
  - Multiple Macs with duplicate display names.
  - Changed local IP addresses (DHCP renewal).
  - Denied local network / camera permissions handling.

### W2 — Real Bidirectional Transfer

- **Scope:**
  - Complete manifest (`POST /v1/transfers`), offers (`GET /v1/offers` 2s foreground polling), decisions (`POST /v1/transfers/{id}/decision`), binary streaming (`PUT` / `GET` with bounded 64–256 KiB buffers), status polling, download receipts, completion, cancellation, and error contract (`400`–`507`).
  - Incremental SHA-256 verification and staging/cleanup.
- **Required Tests:**
  - `0`-byte files, small files, nested relative paths (up to depth 32), and `> 4 GiB` files (`4294967297`+ bytes).
  - SHA-256 integrity mismatches (`422`), filename collisions, path traversal rejection, insufficient storage (`507`), and mid-transfer disconnection cleanup.

### W3 — User Experience

- **Scope:**
  - Android system Share Menu (`ACTION_SEND`, `ACTION_SEND_MULTIPLE`).
  - macOS drag-and-drop and copy/paste over Wi-Fi in the unified macOS UI.
  - Real device connection/trust states and concurrent independent transfer sessions (max 2 active batches per Android device, 2 per pair, 4 per Mac).

### W4 — Cross-Platform Acceptance

- **Scope:**
  - Physical interoperability testing with Android phone, MacBook Air, and MacBook Pro together without internet access.
  - Verify both transfer directions on both Macs, simultaneous sessions, security rejection tests, and USB/MTP regression on macOS.
- **Gate:** No release before physical interoperability and security acceptance.

---

## Team Instructions

- **Android (`dev/android`):** Preserve M2-C architecture (`DeviceRepository`, `TransferRepository`), application ID (`com.droidbridge.android`), and `minSdk = 26`. Replace simulated states incrementally.
- **macOS (`dev/macos`):** Continue approved USB-first development and push verified USB checkpoints. Keep Wi-Fi transport independent of MTP. Isolated W1 implementation is authorized without waiting for complete USB UI.
- **Both Teams:**
  - Read `Docs/PROTOCOL.md` v1.0 before implementation; do not invent incompatible contracts.
  - Update platform `DEVELOPMENT_STATUS.md` after each pushed milestone (protocol version, commit, test evidence, blockers, next task) and read the other platform's status directly from GitHub.
  - Remote filesystem access remains Phase 3; background receiving remains Phase 4 (no always-on Android background receiving guarantee).
  - No Mac-to-Mac transfer, Bluetooth, paid APIs, cloud services, or account authentication.
