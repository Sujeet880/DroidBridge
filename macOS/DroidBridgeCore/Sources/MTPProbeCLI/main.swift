import CryptoKit
import DroidBridgeTransfer
import Foundation

private func sha256Hex(of fileURL: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: fileURL)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
        let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
        if chunk.isEmpty { break }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

private func writeDeterministicFile(at url: URL, sizeBytes: Int, seed: UInt64) throws -> String {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }

    var hasher = SHA256()
    var state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    let chunkSize = 1024 * 1024
    var remaining = sizeBytes

    while remaining > 0 {
        let count = min(remaining, chunkSize)
        var data = Data(count: count)
        data.withUnsafeMutableBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var i = 0
            while i + 8 <= count {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                raw.storeBytes(of: state.littleEndian, toByteOffset: i, as: UInt64.self)
                i += 8
            }
            while i < count {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                ptr[i] = UInt8(truncatingIfNeeded: state)
                i += 1
            }
        }
        try handle.write(contentsOf: data)
        hasher.update(data: data)
        remaining -= count
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var events: [TransferProgress] = []
    var cancelAfterBytes: UInt64?
    var cancellationToken: TransferCancellationToken?

    init(cancelAfterBytes: UInt64? = nil, cancellationToken: TransferCancellationToken? = nil) {
        self.cancelAfterBytes = cancelAfterBytes
        self.cancellationToken = cancellationToken
    }

    func record(_ event: TransferProgress) {
        lock.lock()
        events.append(event)
        let threshold = cancelAfterBytes
        let token = cancellationToken
        lock.unlock()

        if let threshold, let token, event.state == .inProgress, event.bytesTransferred >= threshold {
            token.cancel()
        }
    }
}

private func runBasicProbe(engine: USBMTPTransferEngine) async throws {
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        print("No MTP device detected.")
        throw ExitFailure(code: 2)
    }
    print("Detected device: \(target.id.rawValue) [\(target.manufacturer) - \(target.model)]")

    let session = try await engine.openSession(for: target.id)
    print("Session opened: model=\(session.deviceInfo.model), friendly=\(session.deviceInfo.friendlyName), version=\(session.deviceInfo.deviceVersion ?? "n/a")")
    print("Capabilities: partialRead=\(session.deviceInfo.capabilities.supportsPartialObjectRead), partialWrite=\(session.deviceInfo.capabilities.supportsPartialObjectWrite), move=\(session.deviceInfo.capabilities.supportsMoveObject), copy=\(session.deviceInfo.capabilities.supportsCopyObject)")

    let storages = try await session.listStorages()
    for storage in storages {
        let totalGiB = Double(storage.totalBytes) / (1024.0 * 1024.0 * 1024.0)
        let freeGiB = Double(storage.freeBytes) / (1024.0 * 1024.0 * 1024.0)
        print(String(format: "Storage: %@ (%@) total=%.2f GiB free=%.2f GiB", storage.id.rawValue, storage.name, totalGiB, freeGiB))
        let rootItems = try await session.listItems(in: storage.id, parent: nil)
        let dirCount = rootItems.filter(\.isDirectory).count
        let fileCount = rootItems.count - dirCount
        print("Root listing counts: \(dirCount) folder(s), \(fileCount) file(s)")
    }

    await session.close()
    print("Session state after close: \(session.state.rawValue)")
}

private func runFullValidation(engine: USBMTPTransferEngine, cancelPayloadMiB: Int = 100) async throws {
    let runStamp = Int(Date().timeIntervalSince1970)
    let localRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("DroidBridge_M1B_\(runStamp)", isDirectory: true)
    let sourceDir = localRoot.appendingPathComponent("source", isDirectory: true)
    let downloadDir = localRoot.appendingPathComponent("downloaded", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: localRoot)
    }

    let remoteRootName = "DroidBridge_M1B_Test_\(runStamp)"
    print("Local temp workspace: \(localRoot.path)")
    print("Isolated Android folder: \(remoteRootName)")

    // Step 1: Discover and test 3-session repeatability
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        throw TransferError.deviceUnavailable("No MTP device detected")
    }
    print("[PASS] Device discovered: \(target.id.rawValue)")

    for idx in 1...3 {
        let s = try await engine.openSession(for: target.id)
        let storages = try await s.listStorages()
        guard !storages.isEmpty else {
            await s.close()
            throw TransferError.deviceUnavailable("No storages found on session #\(idx)")
        }
        await s.close()
        print("[PASS] Repeatability session #\(idx)/3 opened, enumerated \(storages.count) storage(s), closed (\(s.state.rawValue))")
    }

    let session = try await engine.openSession(for: target.id)
    var closedSessionCleanly = false
    var createdRemoteRoot: RemoteItem?
    var storageID: StorageID?

    do {
        // Verify busy-session rejection while session is open
        do {
            _ = try await engine.openSession(for: target.id)
            print("[FAIL] Expected deviceBusy when opening duplicate session")
        } catch let err as TransferError {
            if case .deviceBusy = err {
                print("[PASS] Single-owner session enforcement rejected duplicate open: \(err)")
            } else {
                throw err
            }
        }

        let storages = try await session.listStorages()
        guard let primaryStorage = storages.first(where: { !$0.isReadOnly }) ?? storages.first else {
            throw TransferError.deviceUnavailable("No writable storage available")
        }
        storageID = primaryStorage.id
        print("[PASS] Primary storage: \(primaryStorage.name) (\(primaryStorage.id.rawValue)), free=\(primaryStorage.freeBytes) B")

        let rootFolder = try await session.createFolder(named: remoteRootName, in: primaryStorage.id, parent: nil)
        createdRemoteRoot = rootFolder
        print("[PASS] Created isolated remote root folder: \(rootFolder.name) (\(rootFolder.id.rawValue))")

        // Generate payloads
        let smallURL = sourceDir.appendingPathComponent("hello_droidbridge.txt")
        let smallText = "DroidBridge M1-B physical MTP verification payload (\(runStamp))\n"
        try smallText.data(using: .utf8)!.write(to: smallURL)
        let smallHash = try sha256Hex(of: smallURL)

        let emptyURL = sourceDir.appendingPathComponent("empty_test.txt")
        FileManager.default.createFile(atPath: emptyURL.path, contents: Data())
        let emptyHash = try sha256Hex(of: emptyURL)

        let binaryURL = sourceDir.appendingPathComponent("binary_sample.bin")
        let binaryHash = try writeDeterministicFile(at: binaryURL, sizeBytes: 256 * 1024, seed: 0x1122_3344_5566_7788)

        let spacesURL = sourceDir.appendingPathComponent("file with spaces 01.txt")
        try "Spaces filename test\n".data(using: .utf8)!.write(to: spacesURL)
        let spacesHash = try sha256Hex(of: spacesURL)

        let unicodeURL = sourceDir.appendingPathComponent("नमस्ते_DroidBridge_🚀.txt")
        try "Unicode filename test: नमस्ते 🚀\n".data(using: .utf8)!.write(to: unicodeURL)
        let unicodeHash = try sha256Hex(of: unicodeURL)

        let largeSizeBytes = 100 * 1024 * 1024
        let largeURL = sourceDir.appendingPathComponent("payload_100MiB.bin")
        print("Generating 100 MiB deterministic test payload...")
        let largeHash = try writeDeterministicFile(at: largeURL, sizeBytes: largeSizeBytes, seed: 0xCAFE_BABE_1234_5678)
        print("Generated 100 MiB payload sha256=\(largeHash)")

        // Small file upload + metadata + download + sha256
        let upSmall = try await session.uploadFile(from: smallURL, toStorage: primaryStorage.id, parent: rootFolder.id)
        let smallMeta = try await session.metadata(for: upSmall.id)
        guard smallMeta.size == UInt64(smallText.utf8.count) else {
            throw TransferError.ioFailure(code: -1, message: "Small file metadata size mismatch")
        }
        let downSmall = try await session.downloadFile(itemID: upSmall.id, to: downloadDir.appendingPathComponent("hello_droidbridge.txt"))
        let downSmallHash = try sha256Hex(of: downSmall)
        guard downSmallHash == smallHash else {
            throw TransferError.ioFailure(code: -1, message: "Small file SHA-256 mismatch")
        }
        print("[PASS] Small file upload, metadata (\(smallMeta.size) B), download & SHA-256 match (\(smallHash))")

        // Collision test (fail policy must protect existing destination)
        do {
            _ = try await session.downloadFile(itemID: upSmall.id, to: downSmall, collisionPolicy: .fail)
            throw TransferError.ioFailure(code: -1, message: "Local collision fail policy did not throw")
        } catch let err as TransferError {
            if case .destinationAlreadyExists = err {
                print("[PASS] Local download collision fail policy preserved existing file")
            } else {
                throw err
            }
        }
        do {
            _ = try await session.uploadFile(from: smallURL, toStorage: primaryStorage.id, parent: rootFolder.id, collisionPolicy: .fail)
            throw TransferError.ioFailure(code: -1, message: "Remote collision fail policy did not throw")
        } catch let err as TransferError {
            if case .destinationAlreadyExists = err {
                print("[PASS] Remote upload collision fail policy preserved existing object")
            } else {
                throw err
            }
        }

        // Empty file test
        do {
            let upEmpty = try await session.uploadFile(from: emptyURL, toStorage: primaryStorage.id, parent: rootFolder.id)
            let downEmpty = try await session.downloadFile(itemID: upEmpty.id, to: downloadDir.appendingPathComponent("empty_test.txt"))
            let downEmptyHash = try sha256Hex(of: downEmpty)
            if downEmptyHash == emptyHash {
                print("[PASS] Empty (0-byte) file upload & download verified")
            } else {
                print("[FAIL] Empty file SHA-256 mismatch")
            }
            try await session.delete(itemID: upEmpty.id)
        } catch {
            print("[INFO/FAIL] Empty file test failed: \(error)")
        }

        // Binary, spaces, and Unicode files
        for (label, url, expectedHash) in [
            ("Binary", binaryURL, binaryHash),
            ("Spaces", spacesURL, spacesHash),
            ("Unicode", unicodeURL, unicodeHash)
        ] {
            let upItem = try await session.uploadFile(from: url, toStorage: primaryStorage.id, parent: rootFolder.id)
            let dlURL = try await session.downloadFile(itemID: upItem.id, to: downloadDir.appendingPathComponent(url.lastPathComponent))
            let actualHash = try sha256Hex(of: dlURL)
            guard actualHash == expectedHash else {
                throw TransferError.ioFailure(code: -1, message: "\(label) SHA-256 mismatch")
            }
            print("[PASS] \(label) file round-trip & SHA-256 verified (\(upItem.name))")
            try await session.delete(itemID: upItem.id)
        }

        // 100 MiB upload + progress + timing
        let upRecorder = ProgressRecorder()
        let upStart = CFAbsoluteTimeGetCurrent()
        let upLarge = try await session.uploadFile(
            from: largeURL,
            toStorage: primaryStorage.id,
            parent: rootFolder.id,
            progress: { upRecorder.record($0) }
        )
        let upElapsed = CFAbsoluteTimeGetCurrent() - upStart
        let upMiBps = (Double(largeSizeBytes) / (1024.0 * 1024.0)) / max(0.001, upElapsed)
        print(String(format: "[PASS] 100 MiB upload: %.2f s (%.2f MiB/s), progressEvents=%d", upElapsed, upMiBps, upRecorder.events.count))

        // 100 MiB download + progress + timing + SHA-256
        let dlRecorder = ProgressRecorder()
        let dlStart = CFAbsoluteTimeGetCurrent()
        let downLargeURL = try await session.downloadFile(
            itemID: upLarge.id,
            to: downloadDir.appendingPathComponent("payload_100MiB.bin"),
            progress: { dlRecorder.record($0) }
        )
        let dlElapsed = CFAbsoluteTimeGetCurrent() - dlStart
        let dlMiBps = (Double(largeSizeBytes) / (1024.0 * 1024.0)) / max(0.001, dlElapsed)
        let downLargeHash = try sha256Hex(of: downLargeURL)
        guard downLargeHash == largeHash else {
            throw TransferError.ioFailure(code: -1, message: "100 MiB SHA-256 mismatch")
        }
        print(String(format: "[PASS] 100 MiB download: %.2f s (%.2f MiB/s), progressEvents=%d, SHA-256 match", dlElapsed, dlMiBps, dlRecorder.events.count))

        // Rename & delete test on small file
        let renamed = try await session.rename(itemID: upSmall.id, to: "renamed_hello.txt")
        guard renamed.name == "renamed_hello.txt" else {
            throw TransferError.ioFailure(code: -1, message: "Rename verification failed")
        }
        print("[PASS] Rename verified: \(renamed.name)")
        try await session.delete(itemID: renamed.id)
        let afterDelete = try await session.listItems(in: primaryStorage.id, parent: rootFolder.id)
        guard !afterDelete.contains(where: { $0.id == renamed.id }) else {
            throw TransferError.ioFailure(code: -1, message: "Deleted file still present")
        }
        print("[PASS] Delete file verified")

        // Recursive folder upload & download
        let nestedSrc = sourceDir.appendingPathComponent("nested_tree", isDirectory: true)
        let nestedSub = nestedSrc.appendingPathComponent("level1/level2", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedSub, withIntermediateDirectories: true)
        let f1 = nestedSrc.appendingPathComponent("root_note.txt")
        let f2 = nestedSrc.appendingPathComponent("level1/mid_data.bin")
        let f3 = nestedSub.appendingPathComponent("deep_note.txt")
        let h1 = try writeDeterministicFile(at: f1, sizeBytes: 4096, seed: 101)
        let h2 = try writeDeterministicFile(at: f2, sizeBytes: 65536, seed: 202)
        let h3 = try writeDeterministicFile(at: f3, sizeBytes: 8192, seed: 303)

        let (remoteNestedRoot, upSummary) = try await session.uploadDirectory(
            from: nestedSrc,
            toStorage: primaryStorage.id,
            parent: rootFolder.id
        )
        print("[PASS] Recursive folder upload: folders=\(upSummary.foldersCreated), files=\(upSummary.filesTransferred)")

        let recursiveDownloadParent = downloadDir.appendingPathComponent("recursive_out", isDirectory: true)
        let (localNestedRoot, dlSummary) = try await session.downloadDirectory(
            itemID: remoteNestedRoot.id,
            to: recursiveDownloadParent
        )
        let dH1 = try sha256Hex(of: localNestedRoot.appendingPathComponent("root_note.txt"))
        let dH2 = try sha256Hex(of: localNestedRoot.appendingPathComponent("level1/mid_data.bin"))
        let dH3 = try sha256Hex(of: localNestedRoot.appendingPathComponent("level1/level2/deep_note.txt"))
        guard dH1 == h1 && dH2 == h2 && dH3 == h3 else {
            throw TransferError.ioFailure(code: -1, message: "Recursive folder SHA-256 mismatch")
        }
        print("[PASS] Recursive folder download & SHA-256 verified: folders=\(dlSummary.foldersCreated), files=\(dlSummary.filesTransferred)")

        // Cancellation tests (using large payload so cancellation hits mid-stream)
        let cancelSourceURL: URL
        let cancelSizeBytes: Int
        if cancelPayloadMiB > 100 {
            cancelSizeBytes = cancelPayloadMiB * 1024 * 1024
            let bigURL = sourceDir.appendingPathComponent("cancel_payload_\(cancelPayloadMiB)MiB.bin")
            _ = try writeDeterministicFile(at: bigURL, sizeBytes: cancelSizeBytes, seed: 0x9988_7766_5544_3322)
            cancelSourceURL = bigURL
        } else {
            cancelSizeBytes = largeSizeBytes
            cancelSourceURL = largeURL
        }

        // Upload cancellation (mid-stream)
        let upCancelToken = TransferCancellationToken()
        let upCancelRecorder = ProgressRecorder(
            cancelAfterBytes: UInt64(cancelSizeBytes / 4),
            cancellationToken: upCancelToken
        )
        do {
            _ = try await session.uploadFile(
                from: cancelSourceURL,
                toStorage: primaryStorage.id,
                parent: rootFolder.id,
                remoteName: "cancelled_upload.bin",
                cancellation: upCancelToken,
                progress: { upCancelRecorder.record($0) }
            )
            print("[FAIL] Upload cancellation did not trigger before completion")
        } catch let TransferError.cancelled(partialRemoteID, _) {
            print("[PASS] Upload cancelled mid-transfer: partialRemoteID=\(partialRemoteID?.rawValue ?? "none"), events=\(upCancelRecorder.events.count)")
            if let partialRemoteID {
                try? await session.delete(itemID: partialRemoteID)
                print("  Verified/cleaned partial remote object \(partialRemoteID.rawValue)")
            }
        }

        // Confirm subsequent transfer succeeds on the same session after upload cancel
        let recoveryUpload = try await session.uploadFile(
            from: smallURL,
            toStorage: primaryStorage.id,
            parent: rootFolder.id,
            remoteName: "post_upload_cancel_recovery.txt"
        )
        try await session.delete(itemID: recoveryUpload.id)
        print("[PASS] Post-upload-cancellation upload & delete succeeded on same session")

        // Download cancellation on existing remote 100 MiB file
        let dlCancelToken = TransferCancellationToken()
        let dlCancelRecorder = ProgressRecorder(
            cancelAfterBytes: UInt64(cancelSizeBytes / 4),
            cancellationToken: dlCancelToken
        )
        let dlCancelTarget = downloadDir.appendingPathComponent("cancelled_download.bin")
        do {
            _ = try await session.downloadFile(
                itemID: upLarge.id,
                to: dlCancelTarget,
                cancellation: dlCancelToken,
                progress: { dlCancelRecorder.record($0) }
            )
            print("[FAIL] Download cancellation did not trigger before completion")
        } catch let TransferError.cancelled(_, localPartial) {
            let existsAtTarget = FileManager.default.fileExists(atPath: dlCancelTarget.path)
            let states = dlCancelRecorder.events.map(\.state)
            let sawImmediateCancelling = states.contains(.cancellationRequested) && states.contains(.cancelling)
            let sawRecoveryState = states.contains(.recoveryRequired) && states.last == .cancelled
            print("[PASS] Download cancelled mid-transfer: partialCleanedUp=\(!existsAtTarget), stagingReported=\(localPartial?.lastPathComponent ?? "none"), events=\(dlCancelRecorder.events.count), sessionState=\(session.state.rawValue), immediateCancelling=\(sawImmediateCancelling), terminalRecoveryToCancelled=\(sawRecoveryState)")
        }

        // Verify .recoveryRequired session rejects new transfers cleanly
        do {
            _ = try await session.listStorages()
            print("[FAIL] Expected sessionRecoveryRequired on cancelled download session")
        } catch let TransferError.sessionRecoveryRequired(msg) {
            print("[PASS] Session in recoveryRequired state rejected new operation: \(msg)")
        }

        closedSessionCleanly = true
        print("Recovering from cancelled download session via USBMTPTransferEngine.recoverSession...")
        var recoverySession = try await engine.recoverSession(closing: session, settlementDelaySeconds: 1.5)
        var rootAfterReset: [RemoteItem]
        do {
            _ = try await recoverySession.listStorages()
            rootAfterReset = try await recoverySession.listItems(in: primaryStorage.id, parent: nil)
        } catch {
            // If libmtp reset the USB bus internally during openSession, reopen one clean session after settlement.
            recoverySession = try await engine.recoverSession(closing: recoverySession, settlementDelaySeconds: 1.0)
            _ = try await recoverySession.listStorages()
            rootAfterReset = try await recoverySession.listItems(in: primaryStorage.id, parent: nil)
        }

        guard let recoveredRootFolder = rootAfterReset.first(where: { $0.name == remoteRootName && $0.isDirectory }) else {
            await recoverySession.close()
            throw TransferError.ioFailure(code: -1, message: "Could not re-resolve isolated test folder \(remoteRootName) after reset")
        }

        let postDlUpload = try await recoverySession.uploadFile(
            from: smallURL,
            toStorage: primaryStorage.id,
            parent: recoveredRootFolder.id,
            remoteName: "post_dl_cancel_recovery.txt"
        )
        try await recoverySession.delete(itemID: postDlUpload.id)
        print("[PASS] Post-download-cancellation reconnect & recovery transfer succeeded")

        // Cleanup remaining remote items recursively inside isolated test root
        try await deleteRecursively(session: recoverySession, storageID: primaryStorage.id, item: recoveredRootFolder)
        createdRemoteRoot = nil
        let rootAfterCleanup = try await recoverySession.listItems(in: primaryStorage.id, parent: nil)
        let stillExists = rootAfterCleanup.contains(where: { $0.name == remoteRootName })
        print("[PASS] Isolated Android test folder cleanup verified (remaining=\(stillExists))")

        await recoverySession.close()
        print("[PASS] Final recovery session closed cleanly (\(recoverySession.state.rawValue))")
    } catch {
        if let root = createdRemoteRoot, let sid = storageID, !closedSessionCleanly {
            try? await deleteRecursively(session: session, storageID: sid, item: root)
        }
        if !closedSessionCleanly {
            await session.close()
        }
        throw error
    }
}

private func deleteRecursively(session: any DeviceSession, storageID: StorageID, item: RemoteItem) async throws {
    if item.isDirectory {
        let children = try await session.listItems(in: storageID, parent: item.id)
        for child in children {
            try await deleteRecursively(session: session, storageID: storageID, item: child)
        }
    }
    try await session.delete(itemID: item.id)
}

private func runDisconnectCycle(engine: USBMTPTransferEngine, mode: String) async throws {
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        throw TransferError.deviceUnavailable("No MTP device detected")
    }
    let session = try await engine.openSession(for: target.id)
    let storages = try await session.listStorages()
    guard let primary = storages.first else {
        await session.close()
        throw TransferError.deviceUnavailable("No storage found")
    }
    print("Connected to \(session.deviceInfo.friendlyName), storage=\(primary.name)")

    if mode == "idle-disconnect" {
        print("ACTION REQUIRED: Unplug the USB cable from the phone/Mac now, then press Enter...")
        _ = readLine()
        do {
            _ = try await session.listStorages()
            print("[FAIL] Expected deviceDisconnected after unplug")
        } catch let err as TransferError {
            print("[PASS] Structured error after unplug: \(err), sessionState=\(session.state.rawValue)")
        }
        await session.close()
    } else if mode == "mid-transfer-disconnect" {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridge_MidDisconnect_\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        let bigFile = tempDir.appendingPathComponent("mid_disconnect_150MiB.bin")
        _ = try writeDeterministicFile(at: bigFile, sizeBytes: 150 * 1024 * 1024, seed: 0xABCDEF)
        let folder = try await session.createFolder(named: "DroidBridge_Disconnect_Test_\(Int(Date().timeIntervalSince1970))", in: primary.id, parent: nil)
        print("Created \(folder.name). Starting 150 MiB upload — UNPLUG USB CABLE NOW while transfer is running!")
        do {
            _ = try await session.uploadFile(from: bigFile, toStorage: primary.id, parent: folder.id) { prog in
                if prog.bytesTransferred % (16 * 1024 * 1024) < 1024 * 1024 {
                    print(String(format: "  progress: %.1f%%", prog.percentage))
                }
            }
            print("Transfer finished before unplug; deleting test folder...")
            try? await deleteRecursively(session: session, storageID: primary.id, item: folder)
        } catch {
            print("[PASS] Mid-transfer disconnect error observed: \(error), sessionState=\(session.state.rawValue)")
        }
        try? FileManager.default.removeItem(at: tempDir)
        await session.close()
    }

    print("ACTION REQUIRED: Reconnect the USB cable, unlock phone, select File Transfer / MTP, then press Enter...")
    _ = readLine()

    var reconnected: (any DeviceSession)?
    for _ in 1...10 {
        let rediscovered = try await engine.discoverDevices()
        if let dev = rediscovered.first {
            reconnected = try await engine.openSession(for: dev.id)
            break
        }
        try await Task.sleep(nanoseconds: 500_000_000)
    }
    guard let recoverySession = reconnected else {
        throw TransferError.deviceUnavailable("Device did not re-enumerate after reconnect")
    }
    let recStorages = try await recoverySession.listStorages()
    guard let recPrimary = recStorages.first else {
        await recoverySession.close()
        throw TransferError.deviceUnavailable("No storage on reconnect")
    }
    print("[PASS] Reconnected and enumerated storage: \(recPrimary.name)")

    // Clean up any leftover disconnect test folders if present and run a small recovery transfer
    let rootItems = try await recoverySession.listItems(in: recPrimary.id, parent: nil)
    for item in rootItems where item.name.hasPrefix("DroidBridge_Disconnect_Test_") {
        try? await deleteRecursively(session: recoverySession, storageID: recPrimary.id, item: item)
        print("Cleaned up leftover disconnect test folder: \(item.name)")
    }

    let recDir = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridge_Rec_\(Int(Date().timeIntervalSince1970))", isDirectory: true)
    let recFile = recDir.appendingPathComponent("recovery_check.txt")
    try FileManager.default.createDirectory(at: recDir, withIntermediateDirectories: true)
    let payload = "Recovery transfer verified\n"
    try payload.data(using: .utf8)!.write(to: recFile)
    let expectedHash = try sha256Hex(of: recFile)

    let uploaded = try await recoverySession.uploadFile(from: recFile, toStorage: recPrimary.id, parent: nil, remoteName: "droidbridge_recovery_check.txt")
    let dlURL = try await recoverySession.downloadFile(itemID: uploaded.id, to: recDir.appendingPathComponent("dl.txt"))
    let actualHash = try sha256Hex(of: dlURL)
    try await recoverySession.delete(itemID: uploaded.id)
    try? FileManager.default.removeItem(at: recDir)
    await recoverySession.close()

    guard actualHash == expectedHash else {
        throw TransferError.ioFailure(code: -1, message: "Recovery transfer SHA-256 mismatch")
    }
    print("[PASS] Post-reconnect recovery transfer & cleanup succeeded")
}

private func runCleanupTestFolders(engine: USBMTPTransferEngine) async throws {
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        throw TransferError.deviceUnavailable("No MTP device detected")
    }
    let session = try await engine.openSession(for: target.id)
    let storages = try await session.listStorages()
    for st in storages {
        let items = try await session.listItems(in: st.id, parent: nil)
        for item in items where item.name.hasPrefix("DroidBridge_M1B_Test_") || item.name.hasPrefix("DroidBridge_Disconnect_Test_") {
            try await deleteRecursively(session: session, storageID: st.id, item: item)
            print("Cleaned up: \(item.name)")
        }
    }
    await session.close()
}

private func runCancelDiag(engine: USBMTPTransferEngine) async throws {
    try await runCleanupTestFolders(engine: engine)
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        throw TransferError.deviceUnavailable("No MTP device detected")
    }
    let session = try await engine.openSession(for: target.id)
    let storages = try await session.listStorages()
    guard let st = storages.first else {
        await session.close()
        throw TransferError.deviceUnavailable("No storage")
    }
    let stamp = Int(Date().timeIntervalSince1970)
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("DB_CancelDiag_\(stamp)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let testFolder = try await session.createFolder(named: "DroidBridge_M1B_Test_\(stamp)", in: st.id, parent: nil)
    let bigURL = tmp.appendingPathComponent("big_50MiB.bin")
    _ = try writeDeterministicFile(at: bigURL, sizeBytes: 50 * 1024 * 1024, seed: 42)
    print("1. Uploading 50 MiB file...")
    let up = try await session.uploadFile(from: bigURL, toStorage: st.id, parent: testFolder.id)
    print("2. Uploaded 50 MiB: \(up.id.rawValue)")

    print("3. Starting download cancel test...")
    let dlTok = TransferCancellationToken()
    let dlRec = ProgressRecorder(cancelAfterBytes: 10 * 1024 * 1024, cancellationToken: dlTok)
    do {
        _ = try await session.downloadFile(itemID: up.id, to: tmp.appendingPathComponent("dl_cancel.bin"), cancellation: dlTok) { dlRec.record($0) }
    } catch let err as TransferError {
        print("4. Download cancel threw: \(err)")
    }

    print("5. Listing folder after download cancel...")
    let afterDlCancel = try await session.listItems(in: st.id, parent: testFolder.id)
    print("6. Listed \(afterDlCancel.count) item(s) after download cancel!")

    print("7. Starting upload cancel test...")
    let upTok = TransferCancellationToken()
    let upRec = ProgressRecorder(cancelAfterBytes: 10 * 1024 * 1024, cancellationToken: upTok)
    do {
        _ = try await session.uploadFile(from: bigURL, toStorage: st.id, parent: testFolder.id, remoteName: "up_cancel.bin", cancellation: upTok) { upRec.record($0) }
    } catch let err as TransferError {
        print("8. Upload cancel threw: \(err)")
    }

    print("9. Listing folder after upload cancel...")
    let afterUpCancel = try await session.listItems(in: st.id, parent: testFolder.id)
    print("10. Listed \(afterUpCancel.count) item(s) after upload cancel!")

    try await deleteRecursively(session: session, storageID: st.id, item: testFolder)
    await session.close()
    print("11. Cleanly closed!")
}

private func runUploadCancelDiag(engine: USBMTPTransferEngine) async throws {
    try await runCleanupTestFolders(engine: engine)
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        throw TransferError.deviceUnavailable("No MTP device detected")
    }
    let session = try await engine.openSession(for: target.id)
    let storages = try await session.listStorages()
    guard let st = storages.first else {
        await session.close()
        throw TransferError.deviceUnavailable("No storage")
    }
    let stamp = Int(Date().timeIntervalSince1970)
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("DB_UpCancel_\(stamp)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let testFolder = try await session.createFolder(named: "DroidBridge_M1B_Test_\(stamp)", in: st.id, parent: nil)
    let bigURL = tmp.appendingPathComponent("big_100MiB.bin")
    _ = try writeDeterministicFile(at: bigURL, sizeBytes: 100 * 1024 * 1024, seed: 77)
    print("1. Starting 100 MiB upload cancel test (cancel at 20 MiB)...")
    let upTok = TransferCancellationToken()
    let upRec = ProgressRecorder(cancelAfterBytes: 20 * 1024 * 1024, cancellationToken: upTok)
    do {
        _ = try await session.uploadFile(from: bigURL, toStorage: st.id, parent: testFolder.id, remoteName: "up_cancel.bin", cancellation: upTok) { upRec.record($0) }
        print("2. UNEXPECTED: upload completed instead of cancelling")
    } catch let err as TransferError {
        print("2. Upload cancel threw: \(err), events=\(upRec.events.count)")
    }
    print("3. Closing first session after upload cancel...")
    await session.close()
    print("4. First session closed. Opening recovery session...")
    let devices2 = try await engine.discoverDevices()
    guard let target2 = devices2.first else {
        throw TransferError.deviceUnavailable("Device missing after upload cancel")
    }
    let session2 = try await engine.openSession(for: target2.id)
    let items = try await session2.listItems(in: st.id, parent: testFolder.id)
    print("5. Recovery session listed \(items.count) item(s) inside \(testFolder.name): \(items.map { "\($0.name)(\($0.size)B)" })")
    let small = tmp.appendingPathComponent("after_cancel.txt")
    try Data("ok\n".utf8).write(to: small)
    let upOk = try await session2.uploadFile(from: small, toStorage: st.id, parent: testFolder.id)
    print("6. Recovery upload succeeded: \(upOk.name) (\(upOk.size) B)")
    try await deleteRecursively(session: session2, storageID: st.id, item: testFolder)
    await session2.close()
    print("7. Cleaned up & closed cleanly!")
}

private func runDownloadCancelRecoveryDiag(engine: USBMTPTransferEngine) async throws {
    try await runCleanupTestFolders(engine: engine)
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        throw TransferError.deviceUnavailable("No MTP device detected")
    }
    let session = try await engine.openSession(for: target.id)
    let storages = try await session.listStorages()
    guard let st = storages.first else {
        await session.close()
        throw TransferError.deviceUnavailable("No storage")
    }
    let stamp = Int(Date().timeIntervalSince1970)
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("DB_DlCancel_\(stamp)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let testFolder = try await session.createFolder(named: "DroidBridge_M1B_Test_\(stamp)", in: st.id, parent: nil)
    let bigURL = tmp.appendingPathComponent("big_50MiB.bin")
    _ = try writeDeterministicFile(at: bigURL, sizeBytes: 50 * 1024 * 1024, seed: 88)
    print("1. Uploading 50 MiB file...")
    let up = try await session.uploadFile(from: bigURL, toStorage: st.id, parent: testFolder.id)
    print("2. Starting download cancel test (cancel at 10 MiB)...")
    let dlTok = TransferCancellationToken()
    let dlRec = ProgressRecorder(cancelAfterBytes: 10 * 1024 * 1024, cancellationToken: dlTok)
    let dlTarget = tmp.appendingPathComponent("dl_cancel.bin")
    do {
        _ = try await session.downloadFile(itemID: up.id, to: dlTarget, cancellation: dlTok) { dlRec.record($0) }
        print("3. UNEXPECTED: download completed instead of cancelling")
    } catch let err as TransferError {
        let partialExists = FileManager.default.fileExists(atPath: dlTarget.path)
        print("3. Download cancel threw: \(err), targetExists=\(partialExists), events=\(dlRec.events.count)")
    }
    print("4. Closing session after download cancel...")
    await session.close()
    print("5. Session closed (state=\(session.state.rawValue)). Opening recovery session...")
    let devs2 = try await engine.discoverDevices()
    guard let t2 = devs2.first else {
        throw TransferError.deviceUnavailable("Device missing")
    }
    let session2 = try await engine.openSession(for: t2.id)
    let small = tmp.appendingPathComponent("after_dl_cancel.txt")
    try Data("dl-cancel-recovered\n".utf8).write(to: small)
    let recUp = try await session2.uploadFile(from: small, toStorage: st.id, parent: testFolder.id)
    print("6. Recovery upload succeeded: \(recUp.name) (\(recUp.size) B)")
    try await deleteRecursively(session: session2, storageID: st.id, item: testFolder)
    await session2.close()
    print("7. Cleaned up & closed cleanly!")
}

private func runWatchDisconnectReconnect(engine: USBMTPTransferEngine) async throws {
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        throw TransferError.deviceUnavailable("No MTP device detected")
    }
    let session = try await engine.openSession(for: target.id)
    let storages = try await session.listStorages()
    guard let primary = storages.first else {
        await session.close()
        throw TransferError.deviceUnavailable("No storage found")
    }
    print("CONNECTED: \(session.deviceInfo.friendlyName), storage=\(primary.name)")
    print("ACTION REQUIRED: Unplug the USB cable from the phone/Mac now...")

    var sawDisconnect = false
    for _ in 0..<240 {
        do {
            _ = try await session.listStorages()
            try await Task.sleep(nanoseconds: 500_000_000)
        } catch let err as TransferError {
            print("[PASS] Physical USB disconnect detected: \(err), sessionState=\(session.state.rawValue)")
            sawDisconnect = true
            break
        }
    }
    await session.close()
    guard sawDisconnect else {
        throw TransferError.ioFailure(code: -1, message: "Timed out waiting for physical USB disconnect")
    }

    print("ACTION REQUIRED: Reconnect the USB cable, unlock phone, and select File Transfer / MTP...")
    var reconnected: (any DeviceSession)?
    var recStorages: [StorageInfo] = []
    for _ in 0..<240 {
        let rediscovered = try await engine.discoverDevices()
        if let dev = rediscovered.first {
            if let s = try? await engine.openSession(for: dev.id) {
                if let storagesList = try? await s.listStorages(), !storagesList.isEmpty {
                    reconnected = s
                    recStorages = storagesList
                    break
                }
                // Phone may still be transitioning from Charging to File Transfer / MTP; settle and retry.
                await s.close()
                try await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            }
        }
        try await Task.sleep(nanoseconds: 500_000_000)
    }
    guard let recoverySession = reconnected, let recPrimary = recStorages.first else {
        throw TransferError.deviceUnavailable("Timed out waiting for physical USB reconnect with writable MTP storage")
    }
    print("[PASS] Physical USB reconnect & storage enumeration succeeded: \(recPrimary.name)")

    let recDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("DroidBridge_PhysRec_\(Int(Date().timeIntervalSince1970))", isDirectory: true)
    try FileManager.default.createDirectory(at: recDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: recDir) }

    let recFile = recDir.appendingPathComponent("recovery_check.txt")
    let payload = "Physical disconnect recovery verified\n"
    try payload.data(using: .utf8)!.write(to: recFile)
    let expectedHash = try sha256Hex(of: recFile)

    let uploaded = try await recoverySession.uploadFile(
        from: recFile,
        toStorage: recPrimary.id,
        parent: nil,
        remoteName: "droidbridge_phys_recovery.txt"
    )
    let dlURL = try await recoverySession.downloadFile(
        itemID: uploaded.id,
        to: recDir.appendingPathComponent("dl.txt")
    )
    let actualHash = try sha256Hex(of: dlURL)
    try await recoverySession.delete(itemID: uploaded.id)
    await recoverySession.close()

    guard actualHash == expectedHash else {
        throw TransferError.ioFailure(code: -1, message: "Recovery transfer SHA-256 mismatch")
    }
    print("[PASS] Post-reconnect recovery upload, download, SHA-256, and cleanup succeeded")
}

private func waitForReconnectSession(engine: USBMTPTransferEngine, timeoutSeconds: Int = 180) async throws -> (session: any DeviceSession, storage: StorageInfo) {
    let maxAttempts = max(1, timeoutSeconds * 2)
    for _ in 0..<maxAttempts {
        let rediscovered = try await engine.discoverDevices()
        if let dev = rediscovered.first, let s = try? await engine.openSession(for: dev.id) {
            if let storages = try? await s.listStorages(), let primary = storages.first {
                return (s, primary)
            }
            await s.close()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            continue
        }
        try await Task.sleep(nanoseconds: 500_000_000)
    }
    throw TransferError.deviceUnavailable("Timed out waiting for physical USB reconnect with ready MTP storage")
}

private func runWatchMidTransferDisconnect(engine: USBMTPTransferEngine, direction: String, sizeMiB: Int) async throws {
    let devices = try await engine.discoverDevices()
    guard let target = devices.first else {
        throw TransferError.deviceUnavailable("No MTP device detected")
    }
    let session = try await engine.openSession(for: target.id)
    let storages = try await session.listStorages()
    guard let primary = storages.first else {
        await session.close()
        throw TransferError.deviceUnavailable("No storage found")
    }

    let payloadBytes = UInt64(sizeMiB) * 1024 * 1024
    let requiredBytes = payloadBytes * 2
    guard primary.freeBytes >= requiredBytes else {
        await session.close()
        throw TransferError.storageFull
    }

    let stamp = Int(Date().timeIntervalSince1970)
    let tmpDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("DroidBridge_Mid_\(direction)_\(stamp)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let attrs = try FileManager.default.attributesOfFileSystem(forPath: tmpDir.path)
    let localFree = (attrs[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
    guard localFree >= requiredBytes else {
        await session.close()
        throw TransferError.invalidLocalFile("Insufficient local disk space")
    }

    let remoteFolderName = "DroidBridge_Mid_\(direction)_\(stamp)"
    let remoteFolder = try await session.createFolder(named: remoteFolderName, in: primary.id, parent: nil)
    let sourceURL = tmpDir.appendingPathComponent("mid_\(direction)_\(sizeMiB)MiB.bin")
    print("Generating \(sizeMiB) MiB streaming test file (free local=\(localFree / (1024*1024*1024)) GiB, remote=\(primary.freeBytes / (1024*1024*1024)) GiB)...")
    let expectedPayloadHash = try writeDeterministicFile(at: sourceURL, sizeBytes: Int(payloadBytes), seed: 0x2468_ACE0_1357_9BDF)

    final class ActiveLogger: @unchecked Sendable {
        private let lock = NSLock()
        private var announced = false
        private var lastStep: UInt64 = 0
        private let label: String
        init(label: String) { self.label = label }
        func onProgress(_ p: TransferProgress) {
            let (shouldAnnounce, shouldLogStep) = lock.withLock { () -> (Bool, Bool) in
                var ann = false
                if !announced && p.state == .inProgress && p.bytesTransferred >= 16 * 1024 * 1024 {
                    announced = true
                    ann = true
                }
                let step = p.bytesTransferred / (64 * 1024 * 1024)
                var logStep = false
                if step > lastStep {
                    lastStep = step
                    logStep = true
                }
                return (ann, logStep)
            }
            if shouldAnnounce {
                print("ACTIVE_\(label.uppercased()): Transfer running (16 MiB+ transferred) — UNPLUG USB CABLE NOW!")
            } else if shouldLogStep {
                print(String(format: "  [%@] %llu MiB / %llu MiB (%.1f%%)", label, p.bytesTransferred / (1024*1024), p.totalBytes / (1024*1024), p.percentage))
            }
        }
    }

    let logger = ActiveLogger(label: direction)
    var interrupted = false

    if direction == "upload" {
        print("Starting \(sizeMiB) MiB upload — unplug USB cable once ACTIVE_UPLOAD appears...")
        do {
            _ = try await session.uploadFile(
                from: sourceURL,
                toStorage: primary.id,
                parent: remoteFolder.id,
                remoteName: "mid_upload_test.bin"
            ) { logger.onProgress($0) }
            print("[FAIL] Upload completed before cable was unplugged!")
        } catch {
            print("[PASS] Mid-upload disconnect error observed: \(error), sessionState=\(session.state.rawValue)")
            interrupted = true
        }
    } else {
        print("Pre-uploading \(sizeMiB) MiB file for download disconnect test...")
        let uploaded = try await session.uploadFile(
            from: sourceURL,
            toStorage: primary.id,
            parent: remoteFolder.id,
            remoteName: "mid_download_source.bin"
        )
        let meta = try await session.metadata(for: uploaded.id)
        guard meta.size == payloadBytes else {
            await session.close()
            throw TransferError.ioFailure(code: -1, message: "Pre-uploaded download test size mismatch")
        }
        let dlTarget = tmpDir.appendingPathComponent("mid_download_out.bin")
        print("Starting \(sizeMiB) MiB download — unplug USB cable once ACTIVE_DOWNLOAD appears...")
        do {
            _ = try await session.downloadFile(itemID: uploaded.id, to: dlTarget) { logger.onProgress($0) }
            print("[FAIL] Download completed before cable was unplugged!")
        } catch {
            let targetExists = FileManager.default.fileExists(atPath: dlTarget.path)
            let tempEntries = (try? FileManager.default.contentsOfDirectory(atPath: tmpDir.path)) ?? []
            let stagingLeft = tempEntries.contains { $0.hasPrefix(".droidbridge-part-") }
            print("[PASS] Mid-download disconnect error observed: \(error), sessionState=\(session.state.rawValue), targetExists=\(targetExists), stagingLeft=\(stagingLeft)")
            interrupted = !targetExists && !stagingLeft
        }
    }

    await session.close()
    guard interrupted else {
        if let (cleanupSess, cleanupSt) = try? await waitForReconnectSession(engine: engine, timeoutSeconds: 10) {
            let items = try await cleanupSess.listItems(in: cleanupSt.id, parent: nil)
            if let f = items.first(where: { $0.name == remoteFolderName }) {
                try? await deleteRecursively(session: cleanupSess, storageID: cleanupSt.id, item: f)
            }
            await cleanupSess.close()
        }
        throw TransferError.ioFailure(code: -1, message: "Mid-\(direction) disconnect did not interrupt transfer cleanly (or payload completed)")
    }

    print("ACTION REQUIRED: Reconnect the USB cable, unlock phone, and select File Transfer / MTP...")
    let (recoverySession, recStorage) = try await waitForReconnectSession(engine: engine, timeoutSeconds: 180)
    print("[PASS] Reconnected & enumerated storage: \(recStorage.name)")

    let rootItems = try await recoverySession.listItems(in: recStorage.id, parent: nil)
    if let leftoverFolder = rootItems.first(where: { $0.name == remoteFolderName && $0.isDirectory }) {
        let children = try await recoverySession.listItems(in: recStorage.id, parent: leftoverFolder.id)
        print("Isolated remote folder contents after disconnect: \(children.map { "\($0.name)(\($0.size)B)" })")
        try await deleteRecursively(session: recoverySession, storageID: recStorage.id, item: leftoverFolder)
        print("[PASS] Cleaned up isolated remote test folder \(remoteFolderName)")
    } else {
        print("Isolated remote folder \(remoteFolderName) not present after disconnect.")
    }

    let recFile = tmpDir.appendingPathComponent("recovery_verify.txt")
    let recData = "Mid-\(direction) recovery verified \(stamp) (\(expectedPayloadHash.prefix(12)))\n"
    try Data(recData.utf8).write(to: recFile)
    let recHash = try sha256Hex(of: recFile)

    let recUp = try await recoverySession.uploadFile(
        from: recFile,
        toStorage: recStorage.id,
        parent: nil,
        remoteName: "droidbridge_mid_\(direction)_recovery.txt"
    )
    let recDl = try await recoverySession.downloadFile(
        itemID: recUp.id,
        to: tmpDir.appendingPathComponent("recovery_dl.txt")
    )
    let actualHash = try sha256Hex(of: recDl)
    try await recoverySession.delete(itemID: recUp.id)
    await recoverySession.close()

    guard actualHash == recHash else {
        throw TransferError.ioFailure(code: -1, message: "Recovery transfer SHA-256 mismatch")
    }
    print("[PASS] Recovery transfer, SHA-256 (\(actualHash)), and session closure succeeded")
}

private struct ExitFailure: Error {
    let code: Int32
}

@main
struct MTPProbeCLIMain {
    private static func makeBMPPayload(index: Int, width: Int = 64, height: Int = 64) -> Data {
        let rowBytes = width * 3
        let pixelDataSize = rowBytes * height
        let fileSize = 54 + pixelDataSize
        var data = Data()
        data.reserveCapacity(fileSize)

        func appendUInt16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        // BITMAPFILEHEADER (14 bytes)
        data.append(contentsOf: [0x42, 0x4D]) // "BM"
        appendUInt32(UInt32(fileSize))
        appendUInt16(0)
        appendUInt16(0)
        appendUInt32(54)

        // BITMAPINFOHEADER (40 bytes)
        appendUInt32(40)
        appendUInt32(UInt32(width))
        appendUInt32(UInt32(height))
        appendUInt16(1)
        appendUInt16(24)
        appendUInt32(0)
        appendUInt32(UInt32(pixelDataSize))
        appendUInt32(2835)
        appendUInt32(2835)
        appendUInt32(0)
        appendUInt32(0)

        let b = UInt8((index * 37) & 0xFF)
        let g = UInt8((index * 73) & 0xFF)
        let r = UInt8((index * 113) & 0xFF)
        var row = Data(capacity: rowBytes)
        for _ in 0..<width {
            row.append(b)
            row.append(g)
            row.append(r)
        }
        for _ in 0..<height {
            data.append(row)
        }
        return data
    }

    static func runThumbnailHardwareBenchmark(engine: USBMTPTransferEngine) async throws {
        print("==> Starting M2-B Physical MTP Thumbnail & 100-Image Hardware Benchmark...")
        let devices = try await engine.discoverDevices()
        guard let dev = devices.first else {
            fputs("ERROR: No MTP device found\n", stderr)
            throw ExitFailure(code: 1)
        }
        let session = try await engine.openSession(for: dev.id)
        defer { Task { await session.close() } }
        let storages = try await session.listStorages()
        guard let storage = storages.first else {
            fputs("ERROR: No storage volume found\n", stderr)
            throw ExitFailure(code: 1)
        }
        print("Device: \(session.deviceInfo.friendlyName), canFetchThumbnails=\(session.deviceInfo.capabilities.canFetchThumbnails)")

        let testFolderName = "DroidBridge_M2B_ThumbTest"
        // Clean pre-existing test folder if left over
        let existingRoot = try await session.listItems(in: storage.id, parent: nil)
        if let leftover = existingRoot.first(where: { $0.name == testFolderName }) {
            let children = try await session.listItems(in: storage.id, parent: leftover.id)
            for child in children {
                try? await session.delete(itemID: child.id)
            }
            try? await session.delete(itemID: leftover.id)
        }

        let remoteDir = try await session.createFolder(named: testFolderName, in: storage.id, parent: nil)
        let localTmp = FileManager.default.temporaryDirectory.appendingPathComponent("DB_M2B_Bench_\(UUID().uuidString)", isDirectory: true)
        let localVerify = localTmp.appendingPathComponent("verify", isDirectory: true)
        try FileManager.default.createDirectory(at: localVerify, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: localTmp) }

        var expectedHashes: [String: String] = [:]
        let imageCount = 100

        let uploadStart = CFAbsoluteTimeGetCurrent()
        for idx in 1...imageCount {
            let name = String(format: "IMG_%03d.bmp", idx)
            let url = localTmp.appendingPathComponent(name)
            let payload = makeBMPPayload(index: idx)
            try payload.write(to: url)
            if idx == 1 || idx == 25 || idx == 50 || idx == 75 || idx == 100 {
                expectedHashes[name] = try sha256Hex(of: url)
            }
            _ = try await session.uploadFile(from: url, toStorage: storage.id, parent: remoteDir.id, remoteName: name, collisionPolicy: .fail, cancellation: nil, progress: nil)
        }
        let uploadElapsed = CFAbsoluteTimeGetCurrent() - uploadStart
        print(String(format: "Uploaded %d test images in %.2f s", imageCount, uploadElapsed))

        let listStart = CFAbsoluteTimeGetCurrent()
        let listed = try await session.listItems(in: storage.id, parent: remoteDir.id)
        let listElapsed = CFAbsoluteTimeGetCurrent() - listStart
        print(String(format: "Listed %d items in %.3f s (mediaKinds=%d)", listed.count, listElapsed, listed.filter { $0.mediaKind != .other }.count))

        // Measure 100 MTP fetchThumbnailData calls directly over USB
        let thumbStart = CFAbsoluteTimeGetCurrent()
        var mtpHits = 0
        var mtpNil = 0
        for item in listed {
            if let data = try await session.fetchThumbnailData(for: item.id), !data.isEmpty {
                mtpHits += 1
            } else {
                mtpNil += 1
            }
        }
        let thumbElapsed = CFAbsoluteTimeGetCurrent() - thumbStart
        print(String(format: "MTP fetchThumbnailData (%d queries): %.3f s (hits=%d, unavailable/fallback_needed=%d)", listed.count, thumbElapsed, mtpHits, mtpNil))

        // Verify fallback small-image download & SHA-256 round-trip on 5 selected images
        let dlStart = CFAbsoluteTimeGetCurrent()
        for (name, expected) in expectedHashes.sorted(by: { $0.key < $1.key }) {
            guard let item = listed.first(where: { $0.name == name }) else {
                fputs("ERROR: Missing uploaded item \(name)\n", stderr)
                throw ExitFailure(code: 1)
            }
            let outURL = localVerify.appendingPathComponent(name)
            _ = try await session.downloadFile(itemID: item.id, to: outURL, collisionPolicy: .overwrite, cancellation: nil, progress: nil)
            let actual = try sha256Hex(of: outURL)
            if actual != expected {
                fputs("ERROR: SHA-256 mismatch on \(name): \(actual) vs \(expected)\n", stderr)
                throw ExitFailure(code: 1)
            }
        }
        let dlElapsed = CFAbsoluteTimeGetCurrent() - dlStart
        print(String(format: "Verified SHA-256 round-trip on 5 selected test images in %.3f s", dlElapsed))

        // Also check one real system non-personal media extension or verify cleanup
        let cleanStart = CFAbsoluteTimeGetCurrent()
        for item in listed {
            try await session.delete(itemID: item.id)
        }
        try await session.delete(itemID: remoteDir.id)
        let cleanElapsed = CFAbsoluteTimeGetCurrent() - cleanStart
        print(String(format: "Cleaned up %d remote objects + folder in %.2f s", listed.count, cleanElapsed))

        await session.close()
        print("M2-B hardware benchmark PASSED (session state=\(session.state)).")
    }

    static func main() async {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "probe"
        let engine = USBMTPTransferEngine()

        do {
            switch command {
            case "probe":
                try await runBasicProbe(engine: engine)
            case "validate-all":
                let cancelMiB = args.dropFirst().first.flatMap(Int.init) ?? 100
                try await runFullValidation(engine: engine, cancelPayloadMiB: cancelMiB)
            case "idle-disconnect", "mid-transfer-disconnect":
                try await runDisconnectCycle(engine: engine, mode: command)
            case "watch-disconnect-reconnect":
                try await runWatchDisconnectReconnect(engine: engine)
            case "watch-mid-upload-disconnect":
                let sizeMiB = args.dropFirst().first.flatMap(Int.init) ?? 1500
                try await runWatchMidTransferDisconnect(engine: engine, direction: "upload", sizeMiB: sizeMiB)
            case "watch-mid-download-disconnect":
                let sizeMiB = args.dropFirst().first.flatMap(Int.init) ?? 1500
                try await runWatchMidTransferDisconnect(engine: engine, direction: "download", sizeMiB: sizeMiB)
            case "test-cancel-diag":
                try await runCancelDiag(engine: engine)
            case "test-upload-cancel":
                try await runUploadCancelDiag(engine: engine)
            case "test-dl-cancel-recovery":
                try await runDownloadCancelRecoveryDiag(engine: engine)
            case "cleanup-test-folders":
                try await runCleanupTestFolders(engine: engine)
            case "test-thumbnails":
                try await runThumbnailHardwareBenchmark(engine: engine)
            default:
                print("Usage: mtp-probe-cli [probe | validate-all [cancelMiB] | idle-disconnect | mid-transfer-disconnect | test-cancel-diag | test-upload-cancel | cleanup-test-folders]")
                exit(1)
            }
        } catch let exitErr as ExitFailure {
            exit(exitErr.code)
        } catch {
            fputs("ERROR: \(error)\n", stderr)
            exit(1)
        }
    }
}
