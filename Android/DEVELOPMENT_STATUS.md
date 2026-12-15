# DroidBridge — Android Development Status

- **Current Milestone:** W2 Live Bidirectional Wi-Fi Transfer (`0.2.0`, `versionCode = 7` — **Implemented; Awaiting Physical W2 Interoperability**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`

## W1 & W2 Implementation Status

- **W1 Acceptance Context:** macOS W1 physical acceptance passed at `f2f181c`; Android `0.1.5` (`acc41a0`) verified live pinned TLS 1.3 + HTTP/1.1 `GET /v1/info` against the MacBook Air server on `1206931477134931`.
- **W2 Protocol & Streaming Client (`ProtocolV1Dtos`, `ProtocolJsonParser`, `DroidBridgeApiClient`):** Implemented all Protocol v1.0 W2 routes (`GET /v1/offers`, `POST /v1/transfers`, `GET /v1/transfers/{id}`, `POST /v1/transfers/{id}/decision`, streaming `PUT`/`GET /v1/transfers/{id}/files/{fileId}`, `/receipt`, `/complete`, `/cancel`, `/fail`) with pinned TLS 1.3/1.2, `Protocol.HTTP_1_1`, `128 KiB` streaming buffers, `256 KiB` streaming JSON body cap, `60 s` stream idle timeout, and strict manifest/path/UUID/hash validation.
- **W2 Bidirectional Transfer Coordinator (`WifiTransferCoordinator`, `LocalTransferRepository`, `HomeScreen`, `SendFilesScreen`):**
  - **Mac-to-Android:** Polls `GET /v1/offers` every `2 s` while foregrounded for connected trusted Macs, deduplicates by `(pairId, transferId)`, shows `IncomingTransferOfferCard` with explicit Accept/Reject and SAF/MediaStore destination, streams via `GET` into `ReceivingStorageManager` (verifying byte length + SHA-256 before publishing without overwrite), sends `/receipt` and `/complete`, and preserves verified files on partial failure.
  - **Android-to-Mac:** Precomputes immutable manifest sizes/SHA-256 via `LocalFilePreparer`, `POST`s `/v1/transfers`, polls `/v1/transfers/{id}` for Mac approval, skips already-verified `verifiedFileIds`, streams `PUT` with exact `Content-Length` and source-change detection, and sends `/complete` or independent `/cancel` / `/fail`.

## Automated & Emulator Test Results

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`38` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest`:
  - **API 37 (`Medium_Phone_API_37.0`):** **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Physical Phone (`Infinix X6871`, `1206931477134931`):** `0.2.0` (`versionCode = 7`) installed in place (`adb install -r` -> `Success`), automatically reconnected to **Pritam’s MacBook Air** (`Connected` via authenticated `/v1/info`), and displays **Send Files**.

## Remaining Blockers

- Live physical Mac-to-Android and Android-to-Mac W2 transfers against the running macOS W2 development app remain pending on-device execution.
- W3 (remote browsing) and Phase 4 (background receiving, Share Menu public intent-filter) remain out of scope until W2 physical acceptance.
