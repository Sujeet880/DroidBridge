import DroidBridgeTransfer
import DroidBridgeWiFi
import Foundation

/// Transport-neutral `DeviceSession` backed by Phase 3 `/v1/fs/android/*` relay commands.
public final class WiFiRemoteDeviceSession: DeviceSession, @unchecked Sendable {
    public let deviceInfo: DeviceInfo
    public let pairId: UUID
    private weak var wifiManager: WiFiManager?

    private let lock = NSLock()
    private var _state: SessionState = .connected
    private var metadataCache: [RemoteItemID: (item: RemoteItem, modifiedAtEpochMs: Int64?)] = [:]

    public var state: SessionState {
        lock.withLock { _state }
    }

    public init(pairId: UUID, peerName: String, wifiManager: WiFiManager) {
        self.pairId = pairId
        self.wifiManager = wifiManager
        self.deviceInfo = DeviceInfo(
            id: DeviceID("wifi:\(pairId.uuidString.lowercased())"),
            manufacturer: "Android",
            model: peerName,
            friendlyName: peerName,
            transport: .wifi,
            capabilities: TransferCapabilities(
                canFetchThumbnails: true
            )
        )
    }

    public func close() async {
        lock.withLock { _state = .closed }
    }

    public func listStorages() async throws -> [StorageInfo] {
        guard let wifiManager else { throw TransferError.sessionClosed }
        let grants = await MainActor.run { wifiManager.androidGrants(for: pairId) }
        return grants.map {
            StorageInfo(
                id: StorageID($0.grantId),
                name: $0.name,
                totalBytes: 0,
                freeBytes: 0,
                isReadOnly: $0.access != "read_write"
            )
        }
    }

    public func listItems(in storageID: StorageID, parent: RemoteItemID?) async throws -> [RemoteItem] {
        guard let wifiManager else { throw TransferError.sessionClosed }
        guard let grantId = UUID(uuidString: storageID.rawValue) else {
            throw TransferError.storageNotFound(storageID)
        }
        let pathSegments = parent.map { Self.decodePath(from: $0) } ?? []

        var allEntries: [RemoteEntryDTO] = []
        var cursor: String? = nil
        var safetyPages = 0
        repeat {
            safetyPages += 1
            let res = await wifiManager.dispatchAndroidRelay(
                pairId: pairId,
                op: .list,
                grantId: grantId,
                path: pathSegments,
                cursor: cursor,
                limit: 200
            )
            switch res {
            case .failure(let err):
                if err.code == .expired && cursor != nil {
                    allEntries.removeAll()
                    cursor = nil
                    continue
                }
                throw mapRelayError(err)
            case .success(.json(let dto)):
                allEntries.append(contentsOf: dto.entries ?? [])
                cursor = (dto.truncated == true) ? dto.nextCursor : nil
            case .success(.streamFile):
                cursor = nil
            }
        } while cursor != nil && safetyPages < 25

        let items = allEntries.map { entry -> RemoteItem in
            let segs = pathSegments + [entry.name]
            let itemID = Self.encodeItemID(grantId: storageID.rawValue, path: segs)
            let item = Self.makeRemoteItem(
                itemID: itemID,
                storageID: storageID,
                parentID: parent,
                entry: entry
            )
            lock.withLock {
                metadataCache[itemID] = (item, entry.modifiedAtEpochMs)
            }
            return item
        }
        return items
    }

    public func metadata(for itemID: RemoteItemID) async throws -> RemoteItem {
        if let cached = lock.withLock({ metadataCache[itemID]?.item }) {
            return cached
        }
        guard let wifiManager else { throw TransferError.sessionClosed }
        let (grantStr, segs) = Self.decodeItemID(itemID)
        guard let grantId = UUID(uuidString: grantStr) else {
            throw TransferError.itemNotFound(itemID)
        }
        let res = await wifiManager.dispatchAndroidRelay(pairId: pairId, op: .stat, grantId: grantId, path: segs)
        switch res {
        case .failure(let err):
            throw mapRelayError(err)
        case .success(.json(let dto)):
            guard let entry = dto.entry else { throw TransferError.itemNotFound(itemID) }
            let storageID = StorageID(grantStr)
            let parentSegs = Array(segs.dropLast())
            let parentID = parentSegs.isEmpty ? nil : Self.encodeItemID(grantId: grantStr, path: parentSegs)
            let item = Self.makeRemoteItem(itemID: itemID, storageID: storageID, parentID: parentID, entry: entry)
            lock.withLock { metadataCache[itemID] = (item, entry.modifiedAtEpochMs) }
            return item
        case .success(.streamFile):
            throw TransferError.itemNotFound(itemID)
        }
    }

    public func createFolder(named name: String, in storageID: StorageID, parent: RemoteItemID?) async throws -> RemoteItem {
        guard let wifiManager else { throw TransferError.sessionClosed }
        guard let grantId = UUID(uuidString: storageID.rawValue) else {
            throw TransferError.storageNotFound(storageID)
        }
        let parentPath = parent.map { Self.decodePath(from: $0) } ?? []
        let targetPath = parentPath + [name]
        let res = await wifiManager.dispatchAndroidRelay(
            pairId: pairId,
            op: .mkdir,
            grantId: grantId,
            path: targetPath,
            idempotencyKey: UUID().uuidString.lowercased()
        )
        switch res {
        case .failure(let err):
            throw mapRelayError(err)
        case .success:
            let itemID = Self.encodeItemID(grantId: storageID.rawValue, path: targetPath)
            let item = RemoteItem(
                id: itemID,
                storageID: storageID,
                parentID: parent,
                name: name,
                isDirectory: true,
                size: 0,
                modifiedAt: Date(),
                mediaKind: .folder
            )
            lock.withLock { metadataCache[itemID] = (item, nil) }
            return item
        }
    }

    public func rename(itemID: RemoteItemID, to newName: String) async throws -> RemoteItem {
        guard let wifiManager else { throw TransferError.sessionClosed }
        let (grantStr, segs) = Self.decodeItemID(itemID)
        guard let grantId = UUID(uuidString: grantStr), !segs.isEmpty else {
            throw TransferError.itemNotFound(itemID)
        }
        let cached = lock.withLock { metadataCache[itemID] }
        let res = await wifiManager.dispatchAndroidRelay(
            pairId: pairId,
            op: .rename,
            grantId: grantId,
            path: segs,
            newName: newName,
            expectedModifiedAtEpochMs: cached?.modifiedAtEpochMs,
            idempotencyKey: UUID().uuidString.lowercased()
        )
        switch res {
        case .failure(let err):
            throw mapRelayError(err)
        case .success:
            let parentSegs = Array(segs.dropLast())
            let newPath = parentSegs + [newName]
            let newID = Self.encodeItemID(grantId: grantStr, path: newPath)
            let parentID = parentSegs.isEmpty ? nil : Self.encodeItemID(grantId: grantStr, path: parentSegs)
            let old = cached?.item
            let updated = RemoteItem(
                id: newID,
                storageID: StorageID(grantStr),
                parentID: parentID,
                name: newName,
                isDirectory: old?.isDirectory ?? false,
                size: old?.size ?? 0,
                modifiedAt: Date(),
                mediaKind: old?.mediaKind ?? .other
            )
            lock.withLock {
                metadataCache.removeValue(forKey: itemID)
                metadataCache[newID] = (updated, nil)
            }
            return updated
        }
    }

    public func delete(itemID: RemoteItemID) async throws {
        guard let wifiManager else { throw TransferError.sessionClosed }
        let (grantStr, segs) = Self.decodeItemID(itemID)
        guard let grantId = UUID(uuidString: grantStr), !segs.isEmpty else {
            throw TransferError.itemNotFound(itemID)
        }
        let cached = lock.withLock { metadataCache[itemID] }
        let res = await wifiManager.dispatchAndroidRelay(
            pairId: pairId,
            op: .delete,
            grantId: grantId,
            path: segs,
            expectedModifiedAtEpochMs: cached?.modifiedAtEpochMs,
            idempotencyKey: UUID().uuidString.lowercased()
        )
        switch res {
        case .failure(let err):
            throw mapRelayError(err, itemID: itemID)
        case .success:
            lock.withLock { _ = metadataCache.removeValue(forKey: itemID) }
        }
    }

    public func fetchThumbnailData(for itemID: RemoteItemID) async throws -> Data? {
        guard let wifiManager else { throw TransferError.sessionClosed }
        let (grantStr, segs) = Self.decodeItemID(itemID)
        guard let grantId = UUID(uuidString: grantStr), !segs.isEmpty else { return nil }
        let res = await wifiManager.dispatchAndroidRelay(
            pairId: pairId,
            op: .thumbnail,
            grantId: grantId,
            path: segs,
            maxSize: RemoteFsProtocol.defaultThumbnailSize,
            maxStreamBytes: Int64(RemoteFsProtocol.maxThumbnailBytes)
        )
        switch res {
        case .success(.streamFile(let url, _, _)):
            defer { try? FileManager.default.removeItem(at: url) }
            return try? Data(contentsOf: url)
        default:
            return nil
        }
    }

    public func downloadFile(
        itemID: RemoteItemID,
        to localURL: URL,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> URL {
        guard let wifiManager else { throw TransferError.sessionClosed }
        if cancellation?.isCancelled == true { throw TransferError.cancelled(partialRemoteItem: itemID, localPartialURL: nil) }
        let (grantStr, segs) = Self.decodeItemID(itemID)
        guard let grantId = UUID(uuidString: grantStr), !segs.isEmpty else {
            throw TransferError.itemNotFound(itemID)
        }
        let opID = UUID()
        let startTime = Date()
        let expectedSize = lock.withLock { metadataCache[itemID]?.item.size } ?? 0
        progress?(TransferProgress(operationID: opID, bytesTransferred: 0, totalBytes: expectedSize, elapsedSeconds: 0, state: .inProgress, isCancelled: false))

        let res = await wifiManager.dispatchAndroidRelay(pairId: pairId, op: .download, grantId: grantId, path: segs)
        if cancellation?.isCancelled == true { throw TransferError.cancelled(partialRemoteItem: itemID, localPartialURL: nil) }
        switch res {
        case .failure(let err):
            throw mapRelayError(err, itemID: itemID)
        case .success(.streamFile(let stagedURL, let actualSize, _)):
            defer { try? FileManager.default.removeItem(at: stagedURL) }
            let fm = FileManager.default
            var destURL = localURL
            if fm.fileExists(atPath: destURL.path) {
                switch collisionPolicy {
                case .fail:
                    throw TransferError.destinationAlreadyExists(destURL.lastPathComponent)
                case .skip:
                    return destURL
                case .rename:
                    let parentDir = destURL.deletingLastPathComponent()
                    let existingNames = Set((try? fm.contentsOfDirectory(atPath: parentDir.path)) ?? [])
                    let unique = CollisionResolver.uniqueName(baseName: destURL.lastPathComponent, existingNames: existingNames, isDirectory: false)
                    destURL = parentDir.appendingPathComponent(unique)
                case .overwrite:
                    try? fm.removeItem(at: destURL)
                }
            }
            try fm.moveItem(at: stagedURL, to: destURL)
            let bytes = UInt64(max(0, actualSize))
            progress?(TransferProgress(operationID: opID, bytesTransferred: bytes, totalBytes: bytes, elapsedSeconds: Date().timeIntervalSince(startTime), state: .completed, isCancelled: false))
            return destURL
        case .success(.json):
            throw TransferError.ioFailure(code: 0, message: "Unexpected JSON response for file download.")
        }
    }

    public func uploadFile(
        from localURL: URL,
        toStorage storageID: StorageID,
        parent: RemoteItemID?,
        remoteName: String?,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> RemoteItem {
        guard let wifiManager else { throw TransferError.sessionClosed }
        if cancellation?.isCancelled == true { throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: localURL) }
        guard let grantId = UUID(uuidString: storageID.rawValue) else {
            throw TransferError.storageNotFound(storageID)
        }
        let opID = UUID()
        let startTime = Date()
        let name = remoteName ?? localURL.lastPathComponent
        let parentPath = parent.map { Self.decodePath(from: $0) } ?? []
        let targetPath = parentPath + [name]
        let fileSize = (try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(UInt64.init) ?? 0
        progress?(TransferProgress(operationID: opID, bytesTransferred: 0, totalBytes: fileSize, elapsedSeconds: 0, state: .inProgress, isCancelled: false))

        let overwrite = collisionPolicy == .rename ? "rename" : "fail"
        let res = await wifiManager.dispatchAndroidRelay(
            pairId: pairId,
            op: .upload,
            grantId: grantId,
            path: targetPath,
            overwrite: overwrite,
            idempotencyKey: UUID().uuidString.lowercased(),
            localUploadURL: localURL
        )
        switch res {
        case .failure(let err):
            throw mapRelayError(err)
        case .success(.json):
            progress?(TransferProgress(operationID: opID, bytesTransferred: fileSize, totalBytes: fileSize, elapsedSeconds: Date().timeIntervalSince(startTime), state: .completed, isCancelled: false))
            let itemID = Self.encodeItemID(grantId: storageID.rawValue, path: targetPath)
            return RemoteItem(
                id: itemID,
                storageID: storageID,
                parentID: parent,
                name: name,
                isDirectory: false,
                size: fileSize,
                modifiedAt: Date(),
                mediaKind: Self.inferMediaKind(name: name, isDirectory: false, mimeType: nil)
            )
        case .success(.streamFile):
            throw TransferError.ioFailure(code: 0, message: "Unexpected stream response for file upload.")
        }
    }

    // MARK: - Path / ID Encoding & Mapping

    public static func encodeItemID(grantId: String, path: [String]) -> RemoteItemID {
        let encodedPath = path.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0 }.joined(separator: "/")
        return RemoteItemID("w3:\(grantId.lowercased()):\(encodedPath)")
    }

    public static func decodeItemID(_ itemID: RemoteItemID) -> (grantId: String, path: [String]) {
        let raw = itemID.rawValue
        guard raw.hasPrefix("w3:") else { return ("", []) }
        let rest = raw.dropFirst(3)
        guard let colon = rest.firstIndex(of: ":") else { return (String(rest), []) }
        let gid = String(rest[..<colon])
        let pathPart = String(rest[rest.index(after: colon)...])
        if pathPart.isEmpty { return (gid, []) }
        let segs = pathPart.components(separatedBy: "/").map { $0.removingPercentEncoding ?? $0 }
        return (gid, segs)
    }

    public static func decodePath(from itemID: RemoteItemID) -> [String] {
        decodeItemID(itemID).path
    }

    private static func makeRemoteItem(itemID: RemoteItemID, storageID: StorageID, parentID: RemoteItemID?, entry: RemoteEntryDTO) -> RemoteItem {
        let isDir = entry.kind == "directory"
        let modDate = entry.modifiedAtEpochMs > 0 ? Date(timeIntervalSince1970: TimeInterval(entry.modifiedAtEpochMs) / 1000.0) : nil
        return RemoteItem(
            id: itemID,
            storageID: storageID,
            parentID: parentID,
            name: entry.name,
            isDirectory: isDir,
            size: UInt64(max(0, entry.sizeBytes)),
            modifiedAt: modDate,
            mediaKind: inferMediaKind(name: entry.name, isDirectory: isDir, mimeType: entry.mimeType)
        )
    }

    private static func inferMediaKind(name: String, isDirectory: Bool, mimeType: String?) -> RemoteMediaKind {
        if isDirectory { return .folder }
        let lowerMime = mimeType?.lowercased() ?? ""
        if lowerMime.hasPrefix("image/") { return .image }
        if lowerMime.hasPrefix("video/") { return .video }
        if lowerMime.hasPrefix("audio/") { return .audio }
        let ext = (name as NSString).pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "bmp"].contains(ext) { return .image }
        if ["mp4", "mov", "m4v", "mkv"].contains(ext) { return .video }
        if ["mp3", "m4a", "aac", "wav", "flac"].contains(ext) { return .audio }
        if ["pdf", "txt", "md", "doc", "docx", "xls", "xlsx", "ppt", "pptx"].contains(ext) { return .document }
        return .other
    }

    private func mapRelayError(_ err: RemoteFsHTTPError, itemID: RemoteItemID? = nil) -> TransferError {
        switch err.code {
        case .unauthorized:
            return .deviceDisconnected(err.message)
        case .notFound:
            return .itemNotFound(itemID ?? RemoteItemID(err.message))
        case .conflict:
            if err.message.lowercased().contains("not empty") {
                return .nonEmptyDirectory(itemID ?? RemoteItemID(err.message))
            }
            return .destinationAlreadyExists(err.message)
        case .invalidState:
            return .destinationAlreadyExists(err.message)
        case .denied:
            return .unsupportedOperation(err.message)
        case .invalidRequest:
            return .invalidItemName(err.message)
        case .insufficientStorage:
            return .storageFull
        default:
            return .ioFailure(code: Int32(err.status), message: err.message)
        }
    }
}
