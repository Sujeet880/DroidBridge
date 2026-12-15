# DroidBridge — Android Development Status

- **Current Milestone:** W3 Production UX Refinement (`0.3.1`, `versionCode = 11` — **Built & Tested; Physical Install/Cold-Start Pending Phone Reconnection**)
- **Protocol Version & Baseline:** `Docs/PROTOCOL.md` v1.0 (`9a1a93d51e200339f1c5929f5fe6badea790cf06`)
- **Active Branch:** `dev/android`
- **Accepted Phase 1 Checkpoint:** `1a3568037e7644ec2d44624881ec73962f1dafdd`
- **Local Transfer Engine Checkpoint:** `f9190812aad51128dadd362068d90e1d6cdd9589`
- **W1 Socket-Boundary Fix Checkpoint:** `acc41a018eadf4a2e0375204874a1129bb585de0`
- **W2 Refinement Checkpoint:** `7dc4118` (`0.2.2`, `versionCode = 9`)
- **W3 Share Menu Checkpoint:** `a8a23ab` (`0.3.0`, `versionCode = 10`)

## W3 UX Refinement & Startup Optimization (`0.3.1`)

- **Send Files Thumbnails & Icons (`SendFilesScreen.kt`):** Added asynchronous `Dispatchers.IO` image thumbnail loading (`ContentResolver.loadThumbnail` on API 29+ with `BitmapFactory.decodeStream` `inSampleSize = 4` fallback on API 26–28) and file-type icons (`pickedFileIcon`) in `PickedFileRow`.
- **Startup I/O Offloading (`WifiTransferCoordinator.kt`, `LocalTransferRepository.kt`):** Moved `ReceivingStorageManager(...).cleanupAbandonedStagingFiles()` and `historyStore.loadHistory()` off synchronous initialization onto `scope.launch` (`Dispatchers.IO`).
- **Component Cleanup (`DroidBridgeComponents.kt`):** Replaced deprecated `Icons.Outlined.InsertDriveFile` with `Icons.AutoMirrored.Outlined.InsertDriveFile` and added missing `Icons.Outlined.ArrowUpward` import.

## Automated & Device Verification (`0.3.1`)

- `./gradlew assembleDebug testDebugUnitTest lintDebug`: **PASSED** (`38` unit tests run, `0` failed, `0` skipped; `0` lint errors).
- `./gradlew connectedDebugAndroidTest` (API 37 `Medium_Phone_API_37.0` / `emulator-5554`): **PASSED** (`17` instrumentation tests run, `0` failed, `0` skipped).
- **Emulator (`emulator-5554`):** `0.3.1` (`versionCode = 11`) installed in place (`adb install -r` -> `Success`), cold-launched (`TotalTime: 3040 ms`, `WaitTime: 3066 ms`), and Home screen verified with live DNS-SD discovery.
- **Exported APK:** `~/Desktop/DroidBridge-W3-Test-v0.3.1.apk` (`41M`, SHA-256 `0f36c7fe000a219344148055b9b0ccfb8a11a9564df489d9d52b6749a08112a3`, `minSdkVersion = 26`, `targetSdkVersion = 36`, debug-signed).
- **User-Confirmed Physical Baseline (`0.3.0` / `Infinix X6871`):** W1 pairing/reconnect, bidirectional W2 transfers (`2.1 MB` EMS Mac-to-Android, Android-to-Mac, macOS drag-and-drop), and Gallery Share Menu → Mac image transfer.

## Remaining Blockers

- **Physical Phone Disconnected:** `1206931477134931` (`Infinix X6871`) was not attached over ADB during `0.3.1` verification; physical `adb install -r`, physical cold-start measurement (vs `1119 ms` / `1431 ms`), physical UI screenshots, and remaining interactive W3/W4 tests remain pending reconnection.
- **Phase 3 Remote Folder Browsing:** Remote folder access endpoints are not yet published/approved in `Docs/PROTOCOL.md`.
- **Phase 4 Background Receiving:** Deferred per roadmap.
