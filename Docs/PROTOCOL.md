# DroidBridge — Wi-Fi Transfer Protocol Specification

- **Protocol Version:** 1.0
- **Status:** APPROVED FOR IMPLEMENTATION
- **Approved Date:** 2026-12-13
- **Authority:** Master Control

---

## 1. Transport and Network Architecture

- **Roles:** macOS is the HTTPS server; Android is the sole HTTP client. No inbound Android server is required.
- **Per-Mac Identity:** Each MacBook hosts an independent HTTPS server and persistent device identity.
- **Transfer Directions:**
  - **Phone-to-Mac (`phone_to_mac`):** Android uploads via `HTTP PUT`.
  - **Mac-to-Phone (`mac_to_phone`):** Server-side transfer offer followed by Android polling, explicit user acceptance, and `HTTP GET`.
- **Wire Protocol:** `HTTP/1.1` over authenticated TLS:
  - **Android API 29+:** **TLS 1.3 only**.
  - **Android API 26–28:** **TLS 1.2** with `ECDHE_ECDSA` and `AES-GCM` cipher suites only.
  - **macOS Server:** Supports both approved TLS profiles.
- **Forbidden Transport Behaviors:**
  - No insecure fallback, plaintext HTTP, TLS 1.0/1.1, trust-all certificate verification, HTTP redirects, HTTP proxies, or TLS early data (0-RTT).
  - Android `minSdk` remains `26`. Conscrypt is not mandatory.
  - Android uses maintained OkHttp/Okio versions compatible with the project; macOS uses a maintained HTTP/TLS server library.
  - No handwritten cryptographic algorithms or HTTP parsers.

---

## 2. Device Discovery

- **Protocol:** DNS-SD / mDNS.
- **Service:** `_droidbridge._tcp.local.` (Android `NsdManager` service type: `_droidbridge._tcp`).
- **Port:** Operating-system allocated ephemeral TCP port.
- **TXT Records:**
  - `v=1`
  - `id=<persistent UUID>`
  - `name=<display name>`
- **Resolution:** Resolve port via SRV and addresses via DNS-SD. Support both IPv4 and IPv6, preserving link-local interface scope.
- **Fallbacks & Network Scope:** Provide QR and manual endpoint fallback. Restrict connectivity to directly connected local networks.
- **Trust Rule:** Treat all discovery advertisements as untrusted. Device names and IP addresses are **not** device identities. Never transmit pairing credentials before TLS identity verification.

---

## 3. Device Identity and Secure Pairing

### 3.1 Cryptographic Identities

- **Installation ID:** Each Android and macOS installation generates a persistent **UUIDv4**.
- **Mac TLS Identity:** Each Mac generates a persistent **ECDSA P-256** private key and a self-signed X.509 leaf certificate with `digitalSignature`, `serverAuth`, valid `notBefore`/`notAfter` dates, and SHA-256 signature.
- **Key Protection:** Mac private keys are stored in Keychain-protected storage.
- **Identity Pin:** Lowercase hexadecimal SHA-256 of DER-encoded `SubjectPublicKeyInfo` (`spki`, 64 lowercase hex characters).
  - Certificate renewal using the **same** public key preserves identity.
  - Key changes require explicit re-pairing.
- **Peer-Scoped TLS Verification:** For local self-signed certificates, Android uses a peer-scoped verification policy checking the exact pinned public key, certificate validity dates, self-signature, and TLS proof of possession. Never disable certificate verification globally.

### 3.2 Pairing QR Payload

```json
{
  "v": 1,
  "macId": "<UUID>",
  "name": "<display name>",
  "host": "<literal local IP>",
  "port": 54321,
  "spki": "<64 lowercase hex characters>",
  "invite": "<43-character base64url token>"
}
```

### 3.3 Invitation & Pairing Flow

- **Invitation Token:**
  - 32 cryptographically random bytes, encoded as base64url without padding (43 characters).
  - 120-second expiration, single-use, atomically consumed, stored in memory only, and generated only while the Mac pairing UI is active.
- **Handshake:**
  1. Android scans the QR code, verifies the local endpoint, and establishes pinned TLS to the Mac.
  2. Android sends `POST /v1/pair`:
     ```json
     {
       "v": 1,
       "invite": "<invitation>",
       "phoneId": "<UUID>",
       "name": "<phone display name>"
     }
     ```
  3. Mac verifies the invitation and requests explicit user confirmation (approval timeout: **60 seconds** or remaining invitation lifetime, whichever is shorter).
  4. On approval, Mac returns **HTTP 201**:
     ```json
     {
       "v": 1,
       "macId": "<UUID>",
       "phoneId": "<UUID>",
       "pairId": "<UUID>",
       "token": "<43-character base64url token>"
     }
     ```
- **Bearer Credentials:**
  - Mac generates an independent 32-byte cryptographically random bearer token per paired relationship (43-character base64url without padding). Never derive credentials from device IDs.
  - Mac stores a SHA-256 digest of the credential, pair identity, and permissions in protected storage, comparing digests in constant time.
  - Android stores the credential encrypted with an Android Keystore-backed key in app-private storage, excluded from backups.
  - Subsequent requests include `Authorization: Bearer <token>`. (This is pinned server TLS + client bearer authentication, not mTLS.)
- **Revocation, Rate Limiting & Logging:** Support explicit pairing revocation, credential deletion, and independent Mac trust records. Rate-limit invalid pairing attempts. Never log keys, invitations, credentials, or file contents.

---

## 4. Common API Contract

- **Base Path:** `/v1`
- **Encoding & Validation:** UTF-8 `application/json`. Every JSON request and response MUST contain `"v": 1`.
- **Strict Parsing:** Reject invalid types, missing required fields, duplicate JSON keys, invalid UUIDs, and unsupported protocol versions. Ignore unknown optional fields.
- **Pair Scoping:** All endpoints except `POST /v1/pair` require valid bearer authentication. All transfers and resources are scoped to the authenticated pair; requests for resources belonging to another pair MUST return `404 NOT_FOUND`.

| Method | Route | Purpose |
| --- | --- | --- |
| `POST` | `/v1/pair` | Establish pairing |
| `DELETE` | `/v1/pairing` | Revoke caller pairing |
| `GET` | `/v1/info` | Authenticated identity check |
| `POST` | `/v1/transfers` | Create phone-to-Mac offer |
| `GET` | `/v1/offers` | Retrieve pending Mac-to-phone offers |
| `GET` | `/v1/transfers/{id}` | Transfer status |
| `POST` | `/v1/transfers/{id}/decision` | Accept or reject Mac offer |
| `PUT` | `/v1/transfers/{id}/files/{fileId}` | Upload file stream |
| `GET` | `/v1/transfers/{id}/files/{fileId}` | Download file stream |
| `POST` | `/v1/transfers/{id}/files/{fileId}/receipt` | Verify download receipt |
| `POST` | `/v1/transfers/{id}/complete` | Complete verified batch |
| `POST` | `/v1/transfers/{id}/cancel` | Cancel transfer |
| `POST` | `/v1/transfers/{id}/fail` | Report terminal failure |

### Authenticated Info Response (`GET /v1/info`)

```json
{
  "v": 1,
  "macId": "<UUID>",
  "name": "<name>",
  "pairId": "<UUID>"
}
```

---

## 5. Transfer Manifest

```json
{
  "v": 1,
  "transferId": "<UUID>",
  "direction": "phone_to_mac",
  "files": [
    {
      "fileId": "<UUID>",
      "path": ["folder", "example.txt"],
      "sizeBytes": 3,
      "sha256": "<64 lowercase hex characters>"
    }
  ]
}
```

- **Allowed Directions:** `phone_to_mac`, `mac_to_phone`.
- **Sizes:** Nonnegative signed 64-bit integers (`0` to `Int64.MAX`). Floating-point sizes are invalid.
- **Immutability:** File manifests are immutable after creation.
- **Precomputation:** Precompute size and SHA-256 via streaming before creating the manifest; if necessary, stage unknown-length sources to private temporary storage. Abort if source content changes.

---

## 6. Transfer Lifecycle

- **States:** `pending`, `accepted`, `transferring`, `completed`, `rejected`, `cancelled`, `failed`, `expired`.
- **Explicit Approval:** Recipient explicitly approves the batch and destination. No silent auto-accept by default.

### 6.1 Phone-to-Mac (`phone_to_mac`)

1. Android `POST`s manifest to `/v1/transfers`.
2. Mac returns `HTTP 201` with `v`, `transferId`, and `state: "pending"`.
3. Mac user accepts or rejects.
4. Android polls `GET /v1/transfers/{id}`.
5. Android `PUT`s each accepted file to `/v1/transfers/{id}/files/{fileId}` as `application/octet-stream` with exact `Content-Length`.
6. Mac verifies byte length and SHA-256 before safely publishing the file, returning `v`, `fileId`, and `verified: true`.
7. Android `POST`s `/v1/transfers/{id}/complete` after all files are verified.

### 6.2 Mac-to-Phone (`mac_to_phone`)

1. Mac user creates a local offer.
2. Android polls `GET /v1/offers` every **2 seconds** while in the foreground.
3. Android user selects destination and accepts or rejects via `POST /v1/transfers/{id}/decision` (`{ "v": 1, "accept": true|false }`).
4. Android `GET`s each file from `/v1/transfers/{id}/files/{fileId}` as a binary stream.
5. Android verifies exact byte length and SHA-256 before publishing.
6. Android `POST`s `/v1/transfers/{id}/files/{fileId}/receipt` containing `v`, `sizeBytes`, and `sha256`.
7. Android `POST`s `/v1/transfers/{id}/complete` after all receipts are acknowledged.

### 6.3 Response Contracts & Idempotency

- **Status (`GET /v1/transfers/{id}`):**
  ```json
  {
    "v": 1,
    "manifest": "<manifest object>",
    "state": "accepted",
    "verifiedFileIds": []
  }
  ```
- **Offers (`GET /v1/offers`):** Contains `v` and an array named `offers`.
- **State Transitions:** Create, decision, complete, cancel, and fail responses contain `v`, `transferId`, and `state`.
- **Verification:** File upload/receipt verification responses contain `v`, `fileId`, and boolean `verified`.
- **Completion & Terminal States:** Completion requires every file in the manifest to be verified. Terminal states (`completed`, `rejected`, `cancelled`, `failed`, `expired`) are immutable.
- **Idempotency:** Identical repeated create, decision, receipt, completion, and cancellation requests MUST be idempotent. Conflicting requests return `HTTP 409`.
- **No Overwrite of Verified Uploads:** Already verified uploads MUST NOT overwrite files; query transfer status instead of blindly retransmitting.

---

## 7. Streaming, Limits, and Safety

- **Buffers & Large Files:** Use bounded `64–256 KiB` buffers. Support `0`-byte and `> 4 GiB` files. Never load entire large files into RAM.
- **Integrity & Staging:** Verify SHA-256 and exact `Content-Length`. Stage incomplete files and clean up on failure. Never silently overwrite existing files.
- **Path Safety:** Prevent path traversal (`..`), absolute paths, symlinks, and destination escape. Validate normalized filenames and collisions.
- **Partial Batch Failure:** Preserve already verified, published files if a later file fails; clearly report partial batch failure.
- **Isolation & Concurrency:**
  - Cancellation affects only the target transfer.
  - Use independent control connections for status and cancellation.
  - Maximum **2** concurrent active batches per Android device.
  - Maximum **2** active batches per pair and **4** per Mac.
  - **1** active file stream per batch.
- **Protocol Bounds & Timeouts:**
  - Maximum JSON payload size: **256 KiB**.
  - Maximum batch file count: **1000** files.
  - Maximum relative folder depth: **32**.
  - Pending and accepted idle timeout: **10 minutes**.
  - Stream idle timeout: **60 seconds**.
  - No fixed total timeout for actively progressing large transfers.
  - No resume support in v1.0.
- **Storage Access:** Use Android SAF/MediaStore and user-authorized Mac folders. Do not request unrestricted filesystem access.

---

## 8. Error Contract

```json
{
  "v": 1,
  "error": {
    "code": "INTEGRITY_MISMATCH",
    "message": "File integrity verification failed."
  }
}
```

| HTTP Status | Error Code |
| --- | --- |
| `400` | `INVALID_REQUEST` |
| `401` | `UNAUTHORIZED` |
| `403` | `DENIED` |
| `404` | `NOT_FOUND` |
| `409` | `INVALID_STATE` or `CONFLICT` |
| `410` | `EXPIRED` |
| `413` | `LIMIT_EXCEEDED` |
| `415` | `UNSUPPORTED_MEDIA` |
| `422` | `INTEGRITY_MISMATCH` |
| `426` | `VERSION_UNSUPPORTED` |
| `429` | `RATE_LIMITED` |
| `500` | `INTERNAL` |
| `503` | `UNAVAILABLE` |
| `507` | `INSUFFICIENT_STORAGE` |

Never expose stack traces, credentials, or private filesystem paths in error responses.
