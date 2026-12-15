import DroidBridgeTransfer
import Foundation
import Testing

private final class MockDeviceSession: DeviceSession, @unchecked Sendable {
    let deviceInfo: DeviceInfo
    private let lock = NSLock()
    private var _state: SessionState = .connected
    private var storages: [StorageInfo]
    private var itemsByID: [RemoteItemID: RemoteItem] = [:]
    private var contentsByID: [RemoteItemID: Data] = [:]
    private var nextObjectCounter: UInt32 = 100

    init(deviceInfo: DeviceInfo, storages: [StorageInfo]) {
        self.deviceInfo = deviceInfo
        self.storages = storages
    }

    var state: SessionState {
        lock.withLock { _state }
    }

    func simulateDisconnect() {
        lock.withLock { _state = .disconnected }
    }

    func simulateRecoveryRequired() {
        lock.withLock { _state = .recoveryRequired }
    }

    func close() async {
        lock.withLock {
            if _state != .disconnected && _state != .recoveryRequired {
                _state = .closed
            }
        }
    }

    private func ensureConnected() throws {
        try lock.withLock {
            switch _state {
            case .connected:
                return
            case .recoveryRequired:
                throw TransferError.sessionRecoveryRequired("Simulated recovery required")
            case .disconnected:
                throw TransferError.deviceDisconnected("Simulated disconnect")
            case .busy:
                throw TransferError.deviceBusy("Simulated busy")
            default:
                throw TransferError.sessionClosed
            }
        }
    }

    func listStorages() async throws -> [StorageInfo] {
        try ensureConnected()
        return lock.withLock { storages }
    }

    func listItems(in storageID: StorageID, parent: RemoteItemID?) async throws -> [RemoteItem] {
        try ensureConnected()
        return lock.withLock {
            itemsByID.values.filter { $0.storageID == storageID && $0.parentID == parent }
        }
    }

    func metadata(for itemID: RemoteItemID) async throws -> RemoteItem {
        try ensureConnected()
        return try lock.withLock {
            guard let item = itemsByID[itemID] else {
                throw TransferError.itemNotFound(itemID)
            }
            return item
        }
    }

    func createFolder(named name: String, in storageID: StorageID, parent: RemoteItemID?) async throws -> RemoteItem {
        try ensureConnected()
        try CollisionResolver.validateItemName(name)
        return try lock.withLock {
            if itemsByID.values.contains(where: { $0.storageID == storageID && $0.parentID == parent && $0.name == name }) {
                throw TransferError.destinationAlreadyExists(name)
            }
            nextObjectCounter += 1
            let id = RemoteItemID("mock:\(nextObjectCounter)")
            let item = RemoteItem(id: id, storageID: storageID, parentID: parent, name: name, isDirectory: true, size: 0)
            itemsByID[id] = item
            return item
        }
    }

    func rename(itemID: RemoteItemID, to newName: String) async throws -> RemoteItem {
        try ensureConnected()
        try CollisionResolver.validateItemName(newName)
        return try lock.withLock {
            guard let existing = itemsByID[itemID] else {
                throw TransferError.itemNotFound(itemID)
            }
            let updated = RemoteItem(
                id: existing.id,
                storageID: existing.storageID,
                parentID: existing.parentID,
                name: newName,
                isDirectory: existing.isDirectory,
                size: existing.size,
                modifiedAt: existing.modifiedAt
            )
            itemsByID[itemID] = updated
            return updated
        }
    }

    func delete(itemID: RemoteItemID) async throws {
        try ensureConnected()
        try lock.withLock {
            guard let existing = itemsByID[itemID] else {
                throw TransferError.itemNotFound(itemID)
            }
            if existing.isDirectory && itemsByID.values.contains(where: { $0.parentID == itemID }) {
                throw TransferError.nonEmptyDirectory(itemID)
            }
            itemsByID.removeValue(forKey: itemID)
            contentsByID.removeValue(forKey: itemID)
        }
    }

    func downloadFile(
        itemID: RemoteItemID,
        to localURL: URL,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> URL {
        try ensureConnected()
        if cancellation?.isCancelled == true {
            throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
        }
        let resolved = try CollisionResolver.resolveLocalDestination(desiredURL: localURL, policy: collisionPolicy)
        if !resolved.shouldTransfer {
            return resolved.url
        }
        let (item, data) = try lock.withLock {
            guard let item = itemsByID[itemID], let data = contentsByID[itemID] else {
                throw TransferError.itemNotFound(itemID)
            }
            return (item, data)
        }

        try FileManager.default.createDirectory(at: resolved.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: resolved.url)
        progress?(TransferProgress(operationID: UUID(), bytesTransferred: item.size, totalBytes: item.size, elapsedSeconds: 0.1, state: .completed, isCancelled: false))
        return resolved.url
    }

    func uploadFile(
        from localURL: URL,
        toStorage storageID: StorageID,
        parent: RemoteItemID?,
        remoteName: String?,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> RemoteItem {
        try ensureConnected()
        if cancellation?.isCancelled == true {
            throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
        }
        let data = try Data(contentsOf: localURL)
        let desiredName = remoteName ?? localURL.lastPathComponent
        try CollisionResolver.validateItemName(desiredName)

        let item: RemoteItem = try lock.withLock {
            let siblings = itemsByID.values.filter { $0.storageID == storageID && $0.parentID == parent }
            var finalName = desiredName
            if let existing = siblings.first(where: { $0.name == desiredName }) {
                switch collisionPolicy {
                case .fail:
                    throw TransferError.destinationAlreadyExists(desiredName)
                case .skip:
                    return existing
                case .rename:
                    finalName = CollisionResolver.uniqueName(baseName: desiredName, existingNames: Set(siblings.map(\.name)))
                case .overwrite:
                    itemsByID.removeValue(forKey: existing.id)
                    contentsByID.removeValue(forKey: existing.id)
                }
            }
            nextObjectCounter += 1
            let id = RemoteItemID("mock:\(nextObjectCounter)")
            let created = RemoteItem(id: id, storageID: storageID, parentID: parent, name: finalName, isDirectory: false, size: UInt64(data.count))
            itemsByID[id] = created
            contentsByID[id] = data
            return created
        }

        progress?(TransferProgress(operationID: UUID(), bytesTransferred: item.size, totalBytes: item.size, elapsedSeconds: 0.1, state: .completed, isCancelled: false))
        return item
    }
}

@Suite("DroidBridgeTransfer Unit Tests")
struct TransferEngineTests {
    @Test("Transport-neutral identifiers and models preserve equality and Codable round-trip")
    func modelsRoundTrip() throws {
        let info = DeviceInfo(
            id: DeviceID("usb:0e8d:2008:1:1"),
            manufacturer: "INFINIX",
            model: "Infinix X6871",
            friendlyName: "Infinix GT 20 Pro",
            deviceVersion: "1.0",
            transport: .usbMTP,
            capabilities: TransferCapabilities(supportsPartialObjectRead: true)
        )
        let encoded = try JSONEncoder().encode(info)
        let decoded = try JSONDecoder().decode(DeviceInfo.self, from: encoded)
        #expect(decoded == info)
    }

    @Test("TransferProgress computes percentage, clamping, zero-byte completion, and MiB/s")
    func progressCalculations() {
        let opID = UUID()
        let mid = TransferProgress(
            operationID: opID,
            bytesTransferred: 50 * 1024 * 1024,
            totalBytes: 100 * 1024 * 1024,
            elapsedSeconds: 2.0,
            state: .inProgress,
            isCancelled: false
        )
        #expect(abs(mid.fractionCompleted - 0.5) < 0.0001)
        #expect(abs(mid.percentage - 50.0) < 0.001)
        #expect(abs(mid.mebibytesPerSecond - 25.0) < 0.001)

        let zeroDone = TransferProgress(
            operationID: opID,
            bytesTransferred: 0,
            totalBytes: 0,
            elapsedSeconds: 0.0,
            state: .completed,
            isCancelled: false
        )
        #expect(zeroDone.fractionCompleted == 1.0)
        #expect(zeroDone.percentage == 100.0)
        #expect(zeroDone.bytesPerSecond == 0.0)
    }

    @Test("CollisionPolicy defaults to fail and handles skip, rename, and overwrite safely")
    func collisionHandling() throws {
        #expect(CollisionPolicy.default == .fail)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridge_CollisionTest_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let existingFile = tempDir.appendingPathComponent("sample.txt")
        try Data("orig".utf8).write(to: existingFile)

        #expect(throws: TransferError.destinationAlreadyExists("sample.txt")) {
            _ = try CollisionResolver.resolveLocalDestination(desiredURL: existingFile, policy: .fail)
        }

        let skipped = try CollisionResolver.resolveLocalDestination(desiredURL: existingFile, policy: .skip)
        #expect(skipped.shouldTransfer == false)

        let renamed = try CollisionResolver.resolveLocalDestination(desiredURL: existingFile, policy: .rename)
        #expect(renamed.shouldTransfer == true)
        #expect(renamed.url.lastPathComponent == "sample (1).txt")

        let overwrite = try CollisionResolver.resolveLocalDestination(desiredURL: existingFile, policy: .overwrite)
        #expect(overwrite.shouldTransfer == true)
        #expect(overwrite.replaceExisting == true)

        #expect(throws: TransferError.invalidItemName("bad/name")) {
            try CollisionResolver.validateItemName("bad/name")
        }
    }

    @Test("TransferCancellationToken notifies hooks immediately and is idempotent")
    func cancellationToken() {
        let token = TransferCancellationToken()
        #expect(token.isCancelled == false)

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func inc() {
                lock.lock()
                count += 1
                lock.unlock()
            }
        }

        let counter = Counter()
        let registered = token.registerCancelHook { counter.inc() }
        #expect(registered == true)

        token.cancel()
        token.cancel()
        #expect(token.isCancelled == true)
        #expect(counter.count == 1)

        // Registering after cancellation fires immediately and returns false
        let late = token.registerCancelHook { counter.inc() }
        #expect(late == false)
        #expect(counter.count == 2)
    }

    @Test("RetryPolicy enforces bounded exponential backoff")
    func retryPolicy() {
        let policy = RetryPolicy(maxAttempts: 4, initialDelaySeconds: 0.4, multiplier: 2.0, maxDelaySeconds: 1.0)
        #expect(policy.delay(forAttempt: 1) == 0.0)
        #expect(abs(policy.delay(forAttempt: 2) - 0.4) < 0.0001)
        #expect(abs(policy.delay(forAttempt: 3) - 0.8) < 0.0001)
        #expect(abs(policy.delay(forAttempt: 4) - 1.0) < 0.0001)
    }

    @Test("Session state transitions handle non-empty deletion, disconnect, and closed errors")
    func sessionStateTransitions() async throws {
        let storage = StorageInfo(id: StorageID("s1"), name: "Internal", totalBytes: 1000, freeBytes: 500)
        let device = DeviceInfo(
            id: DeviceID("mock:1"),
            manufacturer: "Mock",
            model: "Test",
            friendlyName: "Test Phone",
            transport: .usbMTP
        )
        let session = MockDeviceSession(deviceInfo: device, storages: [storage])
        #expect(session.state == .connected)

        let folder = try await session.createFolder(named: "Top", in: storage.id, parent: nil)
        _ = try await session.createFolder(named: "Nested", in: storage.id, parent: folder.id)

        await #expect(throws: TransferError.nonEmptyDirectory(folder.id)) {
            try await session.delete(itemID: folder.id)
        }

        session.simulateDisconnect()
        #expect(session.state == .disconnected)
        await #expect(throws: TransferError.deviceDisconnected("Simulated disconnect")) {
            _ = try await session.listStorages()
        }

        let session3 = MockDeviceSession(deviceInfo: device, storages: [storage])
        session3.simulateRecoveryRequired()
        #expect(session3.state == .recoveryRequired)
        await #expect(throws: TransferError.sessionRecoveryRequired("Simulated recovery required")) {
            _ = try await session3.listStorages()
        }
        await session3.close()
        #expect(session3.state == .recoveryRequired)

        let session2 = MockDeviceSession(deviceInfo: device, storages: [storage])
        await session2.close()
        #expect(session2.state == .closed)
        await #expect(throws: TransferError.sessionClosed) {
            _ = try await session2.listStorages()
        }
    }

    @Test("TransferState models cancellationRequested, cancelling, recoveryRequired, and cancelled distinctly")
    func cancellationStateLifecycle() {
        let opID = UUID()
        let states: [TransferState] = [
            .pending,
            .inProgress,
            .cancellationRequested,
            .cancelling,
            .recoveryRequired,
            .cancelled
        ]
        #expect(Set(states).count == 6)

        let cancelling = TransferProgress(
            operationID: opID,
            bytesTransferred: 25,
            totalBytes: 100,
            elapsedSeconds: 1.0,
            state: .cancelling,
            isCancelled: true
        )
        #expect(cancelling.state == .cancelling)
        #expect(cancelling.isCancelled == true)
        #expect(cancelling.percentage == 25.0)
    }

    @Test("Recursive folder upload and download preserve structure and bytes on mock session")
    func recursiveFolderTransfer() async throws {
        let storage = StorageInfo(id: StorageID("s1"), name: "Internal", totalBytes: 100_000, freeBytes: 50_000)
        let device = DeviceInfo(
            id: DeviceID("mock:2"),
            manufacturer: "Mock",
            model: "Test",
            friendlyName: "Test Phone",
            transport: .usbMTP
        )
        let session = MockDeviceSession(deviceInfo: device, storages: [storage])

        let rootTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridge_RecMock_\(UUID().uuidString)", isDirectory: true)
        let srcDir = rootTemp.appendingPathComponent("src_tree", isDirectory: true)
        let subDir = srcDir.appendingPathComponent("nested", isDirectory: true)
        let outDir = rootTemp.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootTemp) }

        try Data("alpha".utf8).write(to: srcDir.appendingPathComponent("a.txt"))
        try Data("beta123".utf8).write(to: subDir.appendingPathComponent("b.txt"))

        let (remoteRoot, upSummary) = try await session.uploadDirectory(from: srcDir, toStorage: storage.id, parent: nil)
        #expect(upSummary.foldersCreated == 2)
        #expect(upSummary.filesTransferred == 2)
        #expect(upSummary.bytesTransferred == 12)

        let (localRoot, dlSummary) = try await session.downloadDirectory(itemID: remoteRoot.id, to: outDir)
        #expect(dlSummary.foldersCreated == 2)
        #expect(dlSummary.filesTransferred == 2)
        #expect(try Data(contentsOf: localRoot.appendingPathComponent("a.txt")) == Data("alpha".utf8))
        #expect(try Data(contentsOf: localRoot.appendingPathComponent("nested/b.txt")) == Data("beta123".utf8))
    }

    @Test("USBMTPTransferEngine rejects invalid device identifiers cleanly")
    func invalidUSBDeviceIdentifier() async {
        let engine = USBMTPTransferEngine()
        await #expect(throws: TransferError.deviceUnavailable("Invalid USB device identifier: invalid-id")) {
            _ = try await engine.openSession(for: DeviceID("invalid-id"))
        }
    }

    @Test("RemoteMediaKind and thumbnail capability preserve defaults and metadata")
    func mediaKindAndThumbnailCapability() throws {
        let caps = TransferCapabilities(canFetchThumbnails: true)
        #expect(caps.canFetchThumbnails == true)
        #expect(TransferCapabilities().canFetchThumbnails == false)

        let dir = RemoteItem(id: RemoteItemID("r0"), storageID: StorageID("s1"), parentID: nil, name: "DCIM", isDirectory: true, size: 0)
        let img = RemoteItem(id: RemoteItemID("r1"), storageID: StorageID("s1"), parentID: dir.id, name: "IMG.jpg", isDirectory: false, size: 1200, mediaKind: .image)
        #expect(dir.mediaKind == .folder)
        #expect(img.mediaKind == .image)

        let encoded = try JSONEncoder().encode(img)
        let decoded = try JSONDecoder().decode(RemoteItem.self, from: encoded)
        #expect(decoded == img)
    }

    @Test("CollisionResolver.uniqueName handles numbered suffixes, Unicode, case-insensitivity, dotfiles, and folders")
    func uniqueNameGenerationEdgeCases() {
        // Basic Photo.jpg -> Photo (1).jpg -> Photo (2).jpg
        #expect(CollisionResolver.uniqueName(baseName: "Photo.jpg", existingNames: ["Photo.jpg"]) == "Photo (1).jpg")
        #expect(CollisionResolver.uniqueName(baseName: "Photo.jpg", existingNames: ["Photo.jpg", "Photo (1).jpg"]) == "Photo (2).jpg")

        // Pre-existing numbered name increments instead of producing Photo (1) (1).jpg
        #expect(CollisionResolver.uniqueName(baseName: "Photo (1).jpg", existingNames: ["Photo (1).jpg", "Photo (2).jpg"]) == "Photo (3).jpg")

        // Case-insensitive collision detection while preserving incoming casing & extension
        #expect(CollisionResolver.uniqueName(baseName: "Photo.JPG", existingNames: ["photo.jpg"]) == "Photo (1).JPG")

        // Unicode filename with extension
        #expect(CollisionResolver.uniqueName(baseName: "नमस्ते_🚀.png", existingNames: ["नमस्ते_🚀.png"]) == "नमस्ते_🚀 (1).png")

        // Hidden dotfile and dotted directory
        #expect(CollisionResolver.uniqueName(baseName: ".gitignore", existingNames: [".gitignore"]) == ".gitignore (1)")
        #expect(CollisionResolver.uniqueName(baseName: "Archive.v1", existingNames: ["archive.v1"], isDirectory: true) == "Archive.v1 (1)")
    }
}
