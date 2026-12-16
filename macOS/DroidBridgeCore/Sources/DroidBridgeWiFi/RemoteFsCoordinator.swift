import CryptoKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

public struct RemoteFsHTTPError: Error, Equatable, Sendable {
    public let status: Int
    public let code: WiFiErrorCode
    public let message: String

    public init(status: Int? = nil, code: WiFiErrorCode, message: String) {
        self.status = status ?? code.defaultHTTPStatus
        self.code = code
        self.message = message
    }
}

public final class RemoteFsDownloadSession: @unchecked Sendable {
    public let grantId: UUID
    public let pairId: UUID
    public let totalBytes: Int64
    public let sha256Hex: String
    private let fileHandle: FileHandle
    private let onFinish: @Sendable () -> Void
    private let isRevokedCheck: @Sendable () -> Bool
    private let lock = NSLock()
    private var finished = false

    init(
        grantId: UUID,
        pairId: UUID,
        totalBytes: Int64,
        sha256Hex: String,
        fileHandle: FileHandle,
        isRevokedCheck: @escaping @Sendable () -> Bool,
        onFinish: @escaping @Sendable () -> Void
    ) {
        self.grantId = grantId
        self.pairId = pairId
        self.totalBytes = totalBytes
        self.sha256Hex = sha256Hex
        self.fileHandle = fileHandle
        self.isRevokedCheck = isRevokedCheck
        self.onFinish = onFinish
    }

    public func readNextChunk() -> Result<Data, RemoteFsHTTPError> {
        if isRevokedCheck() {
            return .failure(RemoteFsHTTPError(code: .denied, message: "Folder access was revoked."))
        }
        do {
            let data = try fileHandle.read(upToCount: WiFiProtocol.streamChunkSizeBytes) ?? Data()
            return .success(data)
        } catch {
            return .failure(RemoteFsHTTPError(code: .internal, message: "Failed to read file."))
        }
    }

    public func finish() {
        lock.withLock {
            guard !finished else { return }
            finished = true
            try? fileHandle.close()
            onFinish()
        }
    }

    deinit {
        finish()
    }
}

public final class RemoteFsUploadSession: @unchecked Sendable {
    private let stagingURL: URL
    private let declaredContentLength: Int64?
    private let expectedSHA256: String?
    private let fileManager: FileManager
    private let isRevokedCheck: @Sendable () -> Bool
    private let onPublish: @Sendable (_ stagingURL: URL, _ actualSize: Int64, _ actualSHA256: String) -> Result<RemoteMutationResponseDTO, RemoteFsHTTPError>
    private let onRelease: @Sendable () -> Void

    private let lock = NSLock()
    private var handle: FileHandle?
    private var hasher = SHA256()
    private var bytesReceived: Int64 = 0
    private var aborted = false
    private var finalized = false

    init(
        stagingURL: URL,
        declaredContentLength: Int64?,
        expectedSHA256: String?,
        fileManager: FileManager = .default,
        isRevokedCheck: @escaping @Sendable () -> Bool,
        onPublish: @escaping @Sendable (_ stagingURL: URL, _ actualSize: Int64, _ actualSHA256: String) -> Result<RemoteMutationResponseDTO, RemoteFsHTTPError>,
        onRelease: @escaping @Sendable () -> Void
    ) throws {
        self.stagingURL = stagingURL
        self.declaredContentLength = declaredContentLength
        self.expectedSHA256 = expectedSHA256?.lowercased()
        self.fileManager = fileManager
        self.isRevokedCheck = isRevokedCheck
        self.onPublish = onPublish
        self.onRelease = onRelease

        let dir = stagingURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = fileManager.createFile(atPath: stagingURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        self.handle = try FileHandle(forWritingTo: stagingURL)
    }

    public func appendChunk(_ data: Data) -> RemoteFsHTTPError? {
        lock.withLock {
            guard !aborted, !finalized else {
                return RemoteFsHTTPError(code: .invalidState, message: "Upload stream is closed.")
            }
            if isRevokedCheck() {
                return RemoteFsHTTPError(code: .denied, message: "Folder access was revoked.")
            }
            bytesReceived += Int64(data.count)
            if let declaredContentLength, bytesReceived > declaredContentLength {
                return RemoteFsHTTPError(code: .invalidRequest, message: "Uploaded bytes exceed Content-Length.")
            }
            hasher.update(data: data)
            if let handle {
                do {
                    try handle.write(contentsOf: data)
                } catch {
                    return RemoteFsHTTPError(code: .insufficientStorage, message: "Failed to write uploaded data.")
                }
            }
            return nil
        }
    }

    public func finalize() -> Result<RemoteMutationResponseDTO, RemoteFsHTTPError> {
        let state: (aborted: Bool, bytes: Int64, digest: String)? = lock.withLock {
            guard !finalized else { return nil }
            finalized = true
            try? handle?.close()
            handle = nil
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            return (aborted, bytesReceived, digest)
        }
        defer {
            try? fileManager.removeItem(at: stagingURL)
            onRelease()
        }
        guard let state, !state.aborted else {
            return .failure(RemoteFsHTTPError(code: .invalidState, message: "Upload was cancelled or aborted."))
        }
        if let declaredContentLength, state.bytes != declaredContentLength {
            return .failure(RemoteFsHTTPError(code: .integrityMismatch, message: "Content-Length mismatch."))
        }
        if let expectedSHA256, !ConstantTime.equals(expectedSHA256, state.digest) {
            return .failure(RemoteFsHTTPError(code: .integrityMismatch, message: "Uploaded file SHA-256 mismatch."))
        }
        return onPublish(stagingURL, state.bytes, state.digest)
    }

    public func abort() {
        lock.withLock {
            guard !finalized else { return }
            aborted = true
            finalized = true
            try? handle?.close()
            handle = nil
            try? fileManager.removeItem(at: stagingURL)
            onRelease()
        }
    }
}

public final class RelayStreamUploadSession: @unchecked Sendable {
    private let stagingURL: URL
    private let declaredContentLength: Int64?
    private let expectedSHA256: String?
    private let maxBytes: Int64?
    private let fileManager: FileManager
    private let onComplete: @Sendable (_ stagingURL: URL, _ size: Int64, _ sha256: String) -> RemoteFsHTTPError?
    private let onAbort: @Sendable () -> Void

    private let lock = NSLock()
    private var handle: FileHandle?
    private var hasher = SHA256()
    private var bytesReceived: Int64 = 0
    private var aborted = false
    private var finalized = false

    init(
        stagingURL: URL,
        declaredContentLength: Int64?,
        expectedSHA256: String?,
        maxBytes: Int64?,
        fileManager: FileManager = .default,
        onComplete: @escaping @Sendable (_ stagingURL: URL, _ size: Int64, _ sha256: String) -> RemoteFsHTTPError?,
        onAbort: @escaping @Sendable () -> Void
    ) throws {
        self.stagingURL = stagingURL
        self.declaredContentLength = declaredContentLength
        self.expectedSHA256 = expectedSHA256?.lowercased()
        self.maxBytes = maxBytes
        self.fileManager = fileManager
        self.onComplete = onComplete
        self.onAbort = onAbort

        try fileManager.createDirectory(at: stagingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = fileManager.createFile(atPath: stagingURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        self.handle = try FileHandle(forWritingTo: stagingURL)
    }

    public func appendChunk(_ data: Data) -> RemoteFsHTTPError? {
        lock.withLock {
            guard !aborted, !finalized else {
                return RemoteFsHTTPError(code: .invalidState, message: "Relay stream closed.")
            }
            bytesReceived += Int64(data.count)
            if let maxBytes, bytesReceived > maxBytes {
                return RemoteFsHTTPError(code: .limitExceeded, message: "Relay stream exceeds size limit.")
            }
            if let declaredContentLength, bytesReceived > declaredContentLength {
                return RemoteFsHTTPError(code: .invalidRequest, message: "Relay bytes exceed Content-Length.")
            }
            hasher.update(data: data)
            if let handle {
                do {
                    try handle.write(contentsOf: data)
                } catch {
                    return RemoteFsHTTPError(code: .insufficientStorage, message: "Failed writing relay stream.")
                }
            }
            return nil
        }
    }

    public func finalize() -> Result<Void, RemoteFsHTTPError> {
        let state: (aborted: Bool, bytes: Int64, digest: String)? = lock.withLock {
            guard !finalized else { return nil }
            finalized = true
            try? handle?.close()
            handle = nil
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            return (aborted, bytesReceived, digest)
        }
        guard let state, !state.aborted else {
            try? fileManager.removeItem(at: stagingURL)
            onAbort()
            return .failure(RemoteFsHTTPError(code: .invalidState, message: "Relay stream aborted."))
        }
        if let declaredContentLength, state.bytes != declaredContentLength {
            try? fileManager.removeItem(at: stagingURL)
            onAbort()
            return .failure(RemoteFsHTTPError(code: .integrityMismatch, message: "Relay Content-Length mismatch."))
        }
        if let expectedSHA256, !ConstantTime.equals(expectedSHA256, state.digest) {
            try? fileManager.removeItem(at: stagingURL)
            onAbort()
            return .failure(RemoteFsHTTPError(code: .integrityMismatch, message: "Relay SHA-256 mismatch."))
        }
        if let err = onComplete(stagingURL, state.bytes, state.digest) {
            try? fileManager.removeItem(at: stagingURL)
            return .failure(err)
        }
        return .success(())
    }

    public func abort() {
        lock.withLock {
            guard !finalized else { return }
            aborted = true
            finalized = true
            try? handle?.close()
            handle = nil
            try? fileManager.removeItem(at: stagingURL)
            onAbort()
        }
    }
}

public enum RelayWaitResult: Sendable {
    case json(AndroidRemoteCommandResponseDTO)
    case streamFile(url: URL, sizeBytes: Int64, sha256Hex: String)
}

/// Coordinates Phase 3 Remote Filesystem v1.1 routes (`/v1/fs/mac/*` and `/v1/fs/android/*`).
public final class RemoteFsCoordinator: @unchecked Sendable {
    private struct ListCursorRecord {
        let token: String
        let pairId: UUID
        let grantId: UUID
        let path: [String]
        let query: String
        let offset: Int
        let expiresAt: Date
    }

    private struct IdempotencyRecord {
        let fingerprint: String
        let status: Int
        let body: Data
        let expiresAt: Date
    }

    private struct ActiveStreamEntry {
        let pairId: UUID
        let grantId: UUID
    }

    private struct RelayPendingRequest {
        let command: AndroidRemoteCommandDTO
        let pairId: UUID
        let grantId: UUID
        let isStreamOp: Bool
        let maxStreamBytes: Int64?
        let stagedUploadURL: URL?
        let stagedUploadSize: Int64?
        let stagedUploadSHA256: String?
        var dispatched: Bool
        let createdAt: Date
        let expiresAt: Date
        var continuation: CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>?
    }

    public static var productionMutationsEnabled: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    public let grantStore: LocalFolderGrantStore
    public let mutationsEnabled: Bool
    private let stagingRoot: URL
    private let fileManager: FileManager
    private let externalActiveStreamCount: @Sendable () -> Int
    private let lock = NSLock()

    private var cursors: [String: ListCursorRecord] = [:]
    private var idempotencyCache: [String: IdempotencyRecord] = [:]
    private var activeStreams: [UUID: ActiveStreamEntry] = [:]

    private var androidGrantsByPair: [UUID: [RemoteGrantDTO]] = [:]
    private var relayRequests: [String: RelayPendingRequest] = [:]
    private var relayPollWaiters: [UUID: [CheckedContinuation<[AndroidRemoteCommandDTO], Never>]] = [:]

    public var onAndroidGrantsChanged: ((_ pairId: UUID, _ grants: [RemoteGrantDTO]) -> Void)?

    public init(
        grantStore: LocalFolderGrantStore = LocalFolderGrantStore(),
        stagingRoot: URL? = nil,
        fileManager: FileManager = .default,
        mutationsEnabled: Bool = RemoteFsCoordinator.productionMutationsEnabled,
        externalActiveStreamCount: @escaping @Sendable () -> Int = { 0 }
    ) {
        self.grantStore = grantStore
        self.mutationsEnabled = mutationsEnabled
        self.fileManager = fileManager
        self.externalActiveStreamCount = externalActiveStreamCount
        if let stagingRoot {
            self.stagingRoot = stagingRoot
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.stagingRoot = appSupport
                .appendingPathComponent("DroidBridge", isDirectory: true)
                .appendingPathComponent("WiFiStaging", isDirectory: true)
                .appendingPathComponent("remote_fs", isDirectory: true)
        }
        try? fileManager.removeItem(at: self.stagingRoot)
        try? fileManager.createDirectory(at: self.stagingRoot, withIntermediateDirectories: true)
    }

    // MARK: - Revocation & Stream Budget

    public func revokePair(_ pairId: UUID) {
        try? grantStore.revokeAllGrants(for: pairId)
        let abortedContinuations: [CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>] = lock.withLock {
            androidGrantsByPair.removeValue(forKey: pairId)
            cursors = cursors.filter { $0.value.pairId != pairId }
            activeStreams = activeStreams.filter { $0.value.pairId != pairId }
            var cbs: [CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>] = []
            for (reqId, req) in relayRequests where req.pairId == pairId {
                if let url = req.stagedUploadURL { try? fileManager.removeItem(at: url) }
                if let cont = req.continuation { cbs.append(cont) }
                relayRequests.removeValue(forKey: reqId)
            }
            if let waiters = relayPollWaiters.removeValue(forKey: pairId) {
                for w in waiters { w.resume(returning: []) }
            }
            return cbs
        }
        for cont in abortedContinuations {
            cont.resume(returning: .failure(RemoteFsHTTPError(code: .unauthorized, message: "Device pairing was revoked.")))
        }
        onAndroidGrantsChanged?(pairId, [])
    }

    public func revokeMacGrant(grantId: UUID, pairId: UUID) throws -> Bool {
        let removed = try grantStore.revokeGrant(grantId: grantId, pairId: pairId)
        lock.withLock {
            cursors = cursors.filter { !($0.value.pairId == pairId && $0.value.grantId == grantId) }
            activeStreams = activeStreams.filter { !($0.value.pairId == pairId && $0.value.grantId == grantId) }
        }
        return removed
    }

    private func isPairOrGrantActive(pairId: UUID, grantId: UUID, requireWrite: Bool = false, requireDelete: Bool = false) -> Bool {
        do {
            _ = try grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId, requireWrite: requireWrite, requireDelete: requireDelete) { _, _ in true }
            return true
        } catch {
            return false
        }
    }

    private func acquireStreamSlot(pairId: UUID, grantId: UUID) -> UUID? {
        lock.withLock {
            let pairCount = activeStreams.values.filter { $0.pairId == pairId }.count
            let totalCount = activeStreams.count + externalActiveStreamCount()
            guard pairCount < RemoteFsProtocol.maxRemoteFsStreamsPerPair,
                  totalCount < WiFiProtocol.maxConcurrentBatchesPerMac else {
                return nil
            }
            let id = UUID()
            activeStreams[id] = ActiveStreamEntry(pairId: pairId, grantId: grantId)
            return id
        }
    }

    private func releaseStreamSlot(_ id: UUID) {
        lock.withLock {
            _ = activeStreams.removeValue(forKey: id)
        }
    }

    // MARK: - Direct Mac FS (`/v1/fs/mac/*`)

    public func listMacGrants(pairId: UUID) -> RemoteGrantsResponseDTO {
        let list = grantStore.listGrants(for: pairId).map {
            RemoteGrantDTO(
                grantId: $0.grantId.uuidString.lowercased(),
                name: $0.name,
                access: $0.access.rawValue,
                allowDelete: $0.allowDelete,
                createdAtEpochMs: $0.createdAtEpochMs
            )
        }
        return RemoteGrantsResponseDTO(grants: list)
    }

    public func listMacDirectory(
        pairId: UUID,
        grantIdStr: String,
        rawPath: String?,
        query: String?,
        cursor: String?,
        limit: Int?
    ) -> Result<RemoteListResponseDTO, RemoteFsHTTPError> {
        guard let grantId = UUID(uuidString: grantIdStr) else {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid grantId."))
        }
        let segments: [String]
        do {
            segments = try parseQueryPathSegments(rawPath)
        } catch let e as RemoteFsHTTPError {
            return .failure(e)
        } catch {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid relative path."))
        }

        let normalizedQuery = (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedQuery.count <= RemoteFsProtocol.maxQueryLength else {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Search query exceeds 128 characters."))
        }

        let resolvedLimit = min(RemoteFsProtocol.maxListLimit, max(1, limit ?? RemoteFsProtocol.defaultListLimit))
        let now = Date()
        var offset = 0
        if let cursor, !cursor.isEmpty {
            let checkResult: Result<Int, RemoteFsHTTPError> = lock.withLock {
                cursors = cursors.filter { $0.value.expiresAt > now }
                guard let rec = cursors.removeValue(forKey: cursor) else {
                    return .failure(RemoteFsHTTPError(code: .expired, message: "Pagination cursor expired or unknown."))
                }
                guard rec.pairId == pairId, rec.grantId == grantId, rec.path == segments, rec.query == normalizedQuery else {
                    return .failure(RemoteFsHTTPError(code: .expired, message: "Pagination cursor does not match request."))
                }
                return .success(rec.offset)
            }
            switch checkResult {
            case .failure(let err): return .failure(err)
            case .success(let off): offset = off
            }
        }

        do {
            let targetURL = try grantStore.resolvePath(segments, inGrant: grantId, pairId: pairId)
            return try grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId) { record, _ in
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDir), isDir.boolValue else {
                    return .failure(RemoteFsHTTPError(code: .notFound, message: "Directory not found."))
                }
                let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
                let children = try fileManager.contentsOfDirectory(at: targetURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
                var entries: [RemoteEntryDTO] = []
                entries.reserveCapacity(children.count)
                for child in children {
                    let name = child.lastPathComponent
                    if !normalizedQuery.isEmpty && name.range(of: normalizedQuery, options: [.caseInsensitive, .diacriticInsensitive]) == nil {
                        continue
                    }
                    if let dto = makeEntryDTO(for: child, grant: record) {
                        entries.append(dto)
                    }
                }
                entries.sort { a, b in
                    if a.kind != b.kind { return a.kind == "directory" }
                    return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
                }
                let startIdx = min(offset, entries.count)
                let endIdx = min(startIdx + resolvedLimit, entries.count)
                let slice = Array(entries[startIdx..<endIdx])
                let hasMore = endIdx < entries.count
                var nextCursor: String?
                if hasMore {
                    let token = UUID().uuidString.lowercased()
                    lock.withLock {
                        cursors[token] = ListCursorRecord(
                            token: token,
                            pairId: pairId,
                            grantId: grantId,
                            path: segments,
                            query: normalizedQuery,
                            offset: endIdx,
                            expiresAt: now.addingTimeInterval(RemoteFsProtocol.cursorTTLSeconds)
                        )
                    }
                    nextCursor = token
                }
                return .success(RemoteListResponseDTO(
                    grantId: grantId.uuidString.lowercased(),
                    path: segments,
                    entries: slice,
                    nextCursor: nextCursor,
                    truncated: hasMore
                ))
            }
        } catch let err as LocalGrantPathError {
            return .failure(mapGrantError(err))
        } catch {
            return .failure(RemoteFsHTTPError(code: .internal, message: "Unable to list directory."))
        }
    }

    public func statMacEntry(pairId: UUID, grantIdStr: String, rawPath: String?) -> Result<RemoteStatResponseDTO, RemoteFsHTTPError> {
        guard let grantId = UUID(uuidString: grantIdStr) else {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid grantId."))
        }
        let segments: [String]
        do {
            segments = try parseQueryPathSegments(rawPath)
        } catch let e as RemoteFsHTTPError {
            return .failure(e)
        } catch {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid relative path."))
        }

        do {
            let targetURL = try grantStore.resolvePath(segments, inGrant: grantId, pairId: pairId)
            return try grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId) { record, _ in
                guard fileManager.fileExists(atPath: targetURL.path),
                      let dto = makeEntryDTO(for: targetURL, grant: record, overrideName: segments.last ?? record.name) else {
                    return .failure(RemoteFsHTTPError(code: .notFound, message: "Item not found."))
                }
                return .success(RemoteStatResponseDTO(grantId: grantId.uuidString.lowercased(), path: segments, entry: dto))
            }
        } catch let err as LocalGrantPathError {
            return .failure(mapGrantError(err))
        } catch {
            return .failure(RemoteFsHTTPError(code: .internal, message: "Unable to inspect item."))
        }
    }

    public func fetchMacThumbnail(pairId: UUID, grantIdStr: String, rawPath: String?, maxSize: Int?) -> Result<(Data, String), RemoteFsHTTPError> {
        guard let grantId = UUID(uuidString: grantIdStr) else {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid grantId."))
        }
        let segments: [String]
        do {
            segments = try parseQueryPathSegments(rawPath)
        } catch let e as RemoteFsHTTPError {
            return .failure(e)
        } catch {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid relative path."))
        }
        let clampedSize = min(RemoteFsProtocol.maxThumbnailSize, max(RemoteFsProtocol.minThumbnailSize, maxSize ?? RemoteFsProtocol.defaultThumbnailSize))

        do {
            let targetURL = try grantStore.resolvePath(segments, inGrant: grantId, pairId: pairId)
            return try grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId) { _, _ in
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDir), !isDir.boolValue else {
                    return .failure(RemoteFsHTTPError(code: .unsupportedMedia, message: "Thumbnails are not supported for directories."))
                }
                guard let jpegData = Self.renderBoundedThumbnailJPEG(for: targetURL, maxPixelSize: clampedSize) else {
                    return .failure(RemoteFsHTTPError(code: .unsupportedMedia, message: "Thumbnail unavailable for this file type."))
                }
                guard jpegData.count <= RemoteFsProtocol.maxThumbnailBytes else {
                    return .failure(RemoteFsHTTPError(code: .limitExceeded, message: "Thumbnail exceeds 256 KiB limit."))
                }
                return .success((jpegData, "image/jpeg"))
            }
        } catch let err as LocalGrantPathError {
            return .failure(mapGrantError(err))
        } catch {
            return .failure(RemoteFsHTTPError(code: .internal, message: "Thumbnail generation failed."))
        }
    }

    public func beginMacDownloadStream(pairId: UUID, grantIdStr: String, rawPath: String?) -> Result<RemoteFsDownloadSession, RemoteFsHTTPError> {
        guard let grantId = UUID(uuidString: grantIdStr) else {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid grantId."))
        }
        let segments: [String]
        do {
            segments = try parseQueryPathSegments(rawPath)
        } catch let e as RemoteFsHTTPError {
            return .failure(e)
        } catch {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid relative path."))
        }

        do {
            let targetURL = try grantStore.resolvePath(segments, inGrant: grantId, pairId: pairId)
            return try grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId) { _, _ in
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDir), !isDir.boolValue else {
                    return .failure(RemoteFsHTTPError(code: .notFound, message: "File not found."))
                }
                guard let slotId = acquireStreamSlot(pairId: pairId, grantId: grantId) else {
                    return .failure(RemoteFsHTTPError(code: .unavailable, message: "Maximum concurrent streams reached."))
                }
                do {
                    let vals = try targetURL.resourceValues(forKeys: [.fileSizeKey])
                    let totalBytes = Int64(vals.fileSize ?? 0)
                    let digest = try Self.streamedSHA256(for: targetURL)
                    let fh = try FileHandle(forReadingFrom: targetURL)
                    return .success(RemoteFsDownloadSession(
                        grantId: grantId,
                        pairId: pairId,
                        totalBytes: totalBytes,
                        sha256Hex: digest,
                        fileHandle: fh,
                        isRevokedCheck: { [weak self] in
                            guard let self else { return true }
                            return !self.isPairOrGrantActive(pairId: pairId, grantId: grantId)
                        },
                        onFinish: { [weak self] in
                            self?.releaseStreamSlot(slotId)
                        }
                    ))
                } catch {
                    releaseStreamSlot(slotId)
                    return .failure(RemoteFsHTTPError(code: .internal, message: "Unable to open file for download."))
                }
            }
        } catch let err as LocalGrantPathError {
            return .failure(mapGrantError(err))
        } catch {
            return .failure(RemoteFsHTTPError(code: .internal, message: "Unable to open file for download."))
        }
    }

    public func beginMacUploadStream(
        pairId: UUID,
        grantIdStr: String,
        rawPath: String?,
        overwrite: String?,
        declaredContentLength: Int64?,
        expectedSHA256: String?,
        idempotencyKey: String?
    ) -> Result<RemoteFsUploadSession, RemoteFsHTTPError> {
        guard mutationsEnabled else {
            return .failure(RemoteFsHTTPError(code: .denied, message: "Remote write and delete operations are gated until Phase 3 security acceptance."))
        }
        guard let grantId = UUID(uuidString: grantIdStr) else {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid grantId."))
        }
        let segments: [String]
        do {
            segments = try parseQueryPathSegments(rawPath)
        } catch let e as RemoteFsHTTPError {
            return .failure(e)
        } catch {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid relative path."))
        }
        guard !segments.isEmpty else {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Target file path is required."))
        }
        let overwriteMode = (overwrite ?? "fail").lowercased()
        guard overwriteMode == "fail" || overwriteMode == "rename" else {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Unsupported overwrite mode."))
        }

        do {
            let parentSegments = Array(segments.dropLast())
            let fileName = segments.last!
            _ = try grantStore.resolvePath(parentSegments, inGrant: grantId, pairId: pairId, requireWrite: true)
            if overwriteMode == "fail" {
                let candidate = try grantStore.resolvePath(segments, inGrant: grantId, pairId: pairId, requireWrite: true)
                if fileManager.fileExists(atPath: candidate.path) {
                    return .failure(RemoteFsHTTPError(code: .conflict, message: "Destination file already exists."))
                }
            }

            guard let slotId = acquireStreamSlot(pairId: pairId, grantId: grantId) else {
                return .failure(RemoteFsHTTPError(code: .unavailable, message: "Maximum concurrent streams reached."))
            }
            let stagingURL = stagingRoot.appendingPathComponent("mac_upload_\(UUID().uuidString.lowercased()).part")
            let session = try RemoteFsUploadSession(
                stagingURL: stagingURL,
                declaredContentLength: declaredContentLength,
                expectedSHA256: expectedSHA256,
                fileManager: fileManager,
                isRevokedCheck: { [weak self] in
                    guard let self else { return true }
                    return !self.isPairOrGrantActive(pairId: pairId, grantId: grantId, requireWrite: true)
                },
                onPublish: { [weak self] tempURL, _, _ in
                    guard let self else {
                        return .failure(RemoteFsHTTPError(code: .internal, message: "Server shutting down."))
                    }
                    do {
                        let parentURL = try self.grantStore.resolvePath(parentSegments, inGrant: grantId, pairId: pairId, requireWrite: true)
                        return try self.grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId, requireWrite: true) { _, _ in
                            var isDir: ObjCBool = false
                            guard self.fileManager.fileExists(atPath: parentURL.path, isDirectory: &isDir), isDir.boolValue else {
                                return .failure(RemoteFsHTTPError(code: .notFound, message: "Destination folder does not exist."))
                            }
                            var finalName = fileName
                            var destURL = parentURL.appendingPathComponent(finalName)
                            if self.fileManager.fileExists(atPath: destURL.path) {
                                guard overwriteMode == "rename" else {
                                    return .failure(RemoteFsHTTPError(code: .conflict, message: "Destination file already exists."))
                                }
                                finalName = Self.uniqueSiblingName(for: fileName, inDirectory: parentURL, fileManager: self.fileManager)
                                destURL = parentURL.appendingPathComponent(finalName)
                            }
                            try self.fileManager.moveItem(at: tempURL, to: destURL)
                            return .success(RemoteMutationResponseDTO(
                                grantId: grantId.uuidString.lowercased(),
                                path: parentSegments + [finalName],
                                ok: true,
                                newName: finalName == fileName ? nil : finalName
                            ))
                        }
                    } catch let err as LocalGrantPathError {
                        return .failure(self.mapGrantError(err))
                    } catch {
                        return .failure(RemoteFsHTTPError(code: .internal, message: "Failed to save uploaded file."))
                    }
                },
                onRelease: { [weak self] in
                    self?.releaseStreamSlot(slotId)
                }
            )
            return .success(session)
        } catch let err as LocalGrantPathError {
            return .failure(mapGrantError(err))
        } catch {
            return .failure(RemoteFsHTTPError(code: .internal, message: "Unable to start upload."))
        }
    }

    public func createMacDirectory(pairId: UUID, request: RemoteMkdirRequestDTO) -> (Int, Data) {
        guard mutationsEnabled else {
            return encodeErr(code: .denied, message: "Remote write and delete operations are gated until Phase 3 security acceptance.")
        }
        guard request.v == WiFiProtocol.version, let grantId = UUID(uuidString: request.grantId) else {
            return encodeErr(code: .invalidRequest, message: "Invalid mkdir request.")
        }
        do {
            try LocalFolderGrantStore.validateRelativeSegments(request.path)
            guard !request.path.isEmpty else {
                return encodeErr(code: .invalidRequest, message: "Folder path cannot be empty.")
            }
        } catch let err as LocalGrantPathError {
            return encodeErr(mapGrantError(err))
        } catch {
            return encodeErr(code: .invalidRequest, message: "Invalid folder path.")
        }

        let fp = "mkdir|\(pairId.uuidString)|\(request.grantId.lowercased())|\(request.path.joined(separator: "/"))"
        if let cached = lookupIdempotency(key: request.idempotencyKey, pairId: pairId, expectedFingerprint: fp) {
            return cached
        }

        do {
            let parentSegs = Array(request.path.dropLast())
            let folderName = request.path.last!
            let parentURL = try grantStore.resolvePath(parentSegs, inGrant: grantId, pairId: pairId, requireWrite: true)
            let result: (Int, Data) = try grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId, requireWrite: true) { _, _ in
                let targetURL = parentURL.appendingPathComponent(folderName, isDirectory: true)
                if fileManager.fileExists(atPath: targetURL.path) {
                    return encodeErr(code: .conflict, message: "A file or folder with that name already exists.")
                }
                try fileManager.createDirectory(at: targetURL, withIntermediateDirectories: false)
                let body = (try? JSONEncoder().encode(RemoteMkdirResponseDTO(grantId: grantId.uuidString.lowercased(), path: request.path, created: true))) ?? Data()
                return (201, body)
            }
            storeIdempotency(key: request.idempotencyKey, pairId: pairId, fingerprint: fp, status: result.0, body: result.1)
            return result
        } catch let err as LocalGrantPathError {
            return encodeErr(mapGrantError(err))
        } catch {
            return encodeErr(code: .internal, message: "Unable to create folder.")
        }
    }

    public func renameMacEntry(pairId: UUID, request: RemoteRenameRequestDTO) -> (Int, Data) {
        guard mutationsEnabled else {
            return encodeErr(code: .denied, message: "Remote write and delete operations are gated until Phase 3 security acceptance.")
        }
        guard request.v == WiFiProtocol.version,
              let grantId = UUID(uuidString: request.grantId),
              !request.path.isEmpty else {
            return encodeErr(code: .invalidRequest, message: "Invalid rename request.")
        }
        do {
            try LocalFolderGrantStore.validateRelativeSegments(request.path)
            try LocalFolderGrantStore.validateRelativeSegments([request.newName])
        } catch let err as LocalGrantPathError {
            return encodeErr(mapGrantError(err))
        } catch {
            return encodeErr(code: .invalidRequest, message: "Invalid name or path.")
        }

        let fp = "rename|\(pairId.uuidString)|\(request.grantId.lowercased())|\(request.path.joined(separator: "/"))|\(request.newName)"
        if let cached = lookupIdempotency(key: request.idempotencyKey, pairId: pairId, expectedFingerprint: fp) {
            return cached
        }

        do {
            let sourceURL = try grantStore.resolvePath(request.path, inGrant: grantId, pairId: pairId, requireWrite: true)
            let parentURL = try grantStore.resolvePath(Array(request.path.dropLast()), inGrant: grantId, pairId: pairId, requireWrite: true)
            let result: (Int, Data) = try grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId, requireWrite: true) { _, _ in
                guard fileManager.fileExists(atPath: sourceURL.path) else {
                    return encodeErr(code: .notFound, message: "Item no longer exists.")
                }
                if let expectedMod = request.expectedModifiedAtEpochMs,
                   let actualMod = modificationEpochMs(of: sourceURL),
                   actualMod != expectedMod {
                    return encodeErr(code: .invalidState, message: "Item was modified since last viewed.")
                }
                let destURL = parentURL.appendingPathComponent(request.newName)
                if fileManager.fileExists(atPath: destURL.path) {
                    return encodeErr(code: .conflict, message: "An item named \"\(request.newName)\" already exists.")
                }
                try fileManager.moveItem(at: sourceURL, to: destURL)
                let newPath = Array(request.path.dropLast()) + [request.newName]
                let body = (try? JSONEncoder().encode(RemoteMutationResponseDTO(grantId: grantId.uuidString.lowercased(), path: newPath, ok: true, newName: request.newName))) ?? Data()
                return (200, body)
            }
            storeIdempotency(key: request.idempotencyKey, pairId: pairId, fingerprint: fp, status: result.0, body: result.1)
            return result
        } catch let err as LocalGrantPathError {
            return encodeErr(mapGrantError(err))
        } catch {
            return encodeErr(code: .internal, message: "Unable to rename item.")
        }
    }

    public func deleteMacEntry(pairId: UUID, request: RemoteDeleteRequestDTO) -> (Int, Data) {
        guard mutationsEnabled else {
            return encodeErr(code: .denied, message: "Remote write and delete operations are gated until Phase 3 security acceptance.")
        }
        guard request.v == WiFiProtocol.version,
              let grantId = UUID(uuidString: request.grantId),
              !request.path.isEmpty else {
            return encodeErr(code: .invalidRequest, message: "Invalid delete request.")
        }
        do {
            try LocalFolderGrantStore.validateRelativeSegments(request.path)
        } catch let err as LocalGrantPathError {
            return encodeErr(mapGrantError(err))
        } catch {
            return encodeErr(code: .invalidRequest, message: "Invalid path.")
        }

        let fp = "delete|\(pairId.uuidString)|\(request.grantId.lowercased())|\(request.path.joined(separator: "/"))"
        if let cached = lookupIdempotency(key: request.idempotencyKey, pairId: pairId, expectedFingerprint: fp) {
            return cached
        }

        do {
            let targetURL = try grantStore.resolvePath(request.path, inGrant: grantId, pairId: pairId, requireWrite: true, requireDelete: true)
            let result: (Int, Data) = try grantStore.withAccessibleGrantRoot(grantId: grantId, pairId: pairId, requireWrite: true, requireDelete: true) { _, _ in
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDir) else {
                    return encodeErr(code: .notFound, message: "Item no longer exists.")
                }
                if let expectedMod = request.expectedModifiedAtEpochMs,
                   let actualMod = modificationEpochMs(of: targetURL),
                   actualMod != expectedMod {
                    return encodeErr(code: .invalidState, message: "Item was modified since last viewed.")
                }
                if isDir.boolValue {
                    let children = try fileManager.contentsOfDirectory(atPath: targetURL.path)
                    if !children.isEmpty {
                        return encodeErr(code: .conflict, message: "Directory is not empty.")
                    }
                }
                try fileManager.removeItem(at: targetURL)
                let body = (try? JSONEncoder().encode(RemoteMutationResponseDTO(grantId: grantId.uuidString.lowercased(), path: request.path, ok: true))) ?? Data()
                return (200, body)
            }
            storeIdempotency(key: request.idempotencyKey, pairId: pairId, fingerprint: fp, status: result.0, body: result.1)
            return result
        } catch let err as LocalGrantPathError {
            return encodeErr(mapGrantError(err))
        } catch {
            return encodeErr(code: .internal, message: "Unable to delete item.")
        }
    }

    // MARK: - Android Relay (`/v1/fs/android/*`)

    public func syncAndroidGrants(pairId: UUID, request: AndroidGrantsSyncRequestDTO) -> (Int, Data) {
        guard request.v == WiFiProtocol.version else {
            return encodeErr(code: .invalidRequest, message: "Unsupported grants payload version.")
        }
        for grant in request.grants {
            if let scope = grant.scope, scope != "selected_folder", scope != "shared_storage" {
                return encodeErr(code: .invalidRequest, message: "Unsupported grant scope.")
            }
        }
        let validIDs = Set(request.grants.map { $0.grantId.lowercased() })
        let aborted: [CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>] = lock.withLock {
            androidGrantsByPair[pairId] = request.grants
            var list: [CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>] = []
            for (reqId, req) in relayRequests where req.pairId == pairId && !validIDs.contains(req.grantId.uuidString.lowercased()) {
                if let url = req.stagedUploadURL { try? fileManager.removeItem(at: url) }
                if let cont = req.continuation { list.append(cont) }
                relayRequests.removeValue(forKey: reqId)
            }
            return list
        }
        for cont in aborted {
            cont.resume(returning: .failure(RemoteFsHTTPError(code: .denied, message: "Android folder permission was revoked.")))
        }
        onAndroidGrantsChanged?(pairId, request.grants)
        let resp = (try? JSONEncoder().encode(RemoteGrantsResponseDTO(grants: request.grants))) ?? Data()
        return (200, resp)
    }

    public func listAndroidGrants(pairId: UUID) -> [RemoteGrantDTO] {
        lock.withLock { androidGrantsByPair[pairId] ?? [] }
    }

    public func pollRelayRequests(pairId: UUID, waitMs: Int?) async -> AndroidRemoteRequestsResponseDTO {
        let boundedWait = min(RemoteFsProtocol.maxRelayWaitMs, max(0, waitMs ?? 0))
        pruneExpiredRelayLocked()

        let immediate = claimPendingRelayCommands(for: pairId)
        if !immediate.isEmpty || boundedWait == 0 {
            return AndroidRemoteRequestsResponseDTO(requests: immediate)
        }

        let delivered: [AndroidRemoteCommandDTO] = await withCheckedContinuation { cont in
            let token = UUID()
            let immediateOrWait: [AndroidRemoteCommandDTO]? = lock.withLock {
                let again = claimPendingRelayCommandsLocked(for: pairId)
                if !again.isEmpty {
                    return again
                }
                relayPollWaiters[pairId, default: []].append(cont)
                return nil
            }
            if let immediateOrWait {
                cont.resume(returning: immediateOrWait)
                return
            }
            _ = token
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(boundedWait)) { [weak self] in
                guard let self else { return }
                let popped = self.lock.withLock { () -> CheckedContinuation<[AndroidRemoteCommandDTO], Never>? in
                    guard var waiters = self.relayPollWaiters[pairId], !waiters.isEmpty else { return nil }
                    let first = waiters.removeFirst()
                    self.relayPollWaiters[pairId] = waiters.isEmpty ? nil : waiters
                    return first
                }
                popped?.resume(returning: [])
            }
        }
        return AndroidRemoteRequestsResponseDTO(requests: delivered)
    }

    public func submitRelayResponse(pairId: UUID, requestId: String, response: AndroidRemoteCommandResponseDTO) -> (Int, Data) {
        let key = requestId.lowercased()
        let pendingCont: CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>? = lock.withLock {
            guard let req = relayRequests[key], req.pairId == pairId else { return nil }
            relayRequests.removeValue(forKey: key)
            if let url = req.stagedUploadURL { try? fileManager.removeItem(at: url) }
            return req.continuation
        }
        guard let pendingCont else {
            return encodeErr(code: .notFound, message: "Relay request not found or already completed.")
        }
        if response.ok {
            pendingCont.resume(returning: .success(.json(response)))
        } else {
            let errCode = response.errorCode.flatMap(WiFiErrorCode.init(rawValue:)) ?? .internal
            pendingCont.resume(returning: .failure(RemoteFsHTTPError(code: errCode, message: response.errorMessage ?? "Phone operation failed.")))
        }
        let ack = (try? JSONEncoder().encode(["v": WiFiProtocol.version])) ?? Data("{\"v\":1}".utf8)
        return (200, ack)
    }

    public func beginRelayStreamUpload(
        pairId: UUID,
        requestId: String,
        declaredContentLength: Int64?,
        expectedSHA256: String?
    ) -> Result<RelayStreamUploadSession, RemoteFsHTTPError> {
        let key = requestId.lowercased()
        let reqInfo: (grantId: UUID, maxBytes: Int64?)? = lock.withLock {
            guard let req = relayRequests[key], req.pairId == pairId, req.isStreamOp else { return nil }
            return (req.grantId, req.maxStreamBytes)
        }
        guard let reqInfo else {
            return .failure(RemoteFsHTTPError(code: .notFound, message: "Relay stream request not found."))
        }
        guard let slotId = acquireStreamSlot(pairId: pairId, grantId: reqInfo.grantId) else {
            return .failure(RemoteFsHTTPError(code: .unavailable, message: "Maximum concurrent streams reached."))
        }
        let stageURL = stagingRoot.appendingPathComponent("relay_in_\(key).part")
        do {
            return .success(try RelayStreamUploadSession(
                stagingURL: stageURL,
                declaredContentLength: declaredContentLength,
                expectedSHA256: expectedSHA256,
                maxBytes: reqInfo.maxBytes,
                fileManager: fileManager,
                onComplete: { [weak self] url, size, digest in
                    guard let self else { return RemoteFsHTTPError(code: .internal, message: "Server closed.") }
                    self.releaseStreamSlot(slotId)
                    let cont = self.lock.withLock { () -> CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>? in
                        guard let req = self.relayRequests.removeValue(forKey: key) else { return nil }
                        return req.continuation
                    }
                    cont?.resume(returning: .success(.streamFile(url: url, sizeBytes: size, sha256Hex: digest)))
                    return nil
                },
                onAbort: { [weak self] in
                    self?.releaseStreamSlot(slotId)
                }
            ))
        } catch {
            releaseStreamSlot(slotId)
            return .failure(RemoteFsHTTPError(code: .internal, message: "Unable to create relay staging file."))
        }
    }

    public func beginRelayStreamDownload(pairId: UUID, requestId: String) -> Result<RemoteFsDownloadSession, RemoteFsHTTPError> {
        let key = requestId.lowercased()
        let info: (grantId: UUID, url: URL, size: Int64, sha256: String)? = lock.withLock {
            guard let req = relayRequests[key],
                  req.pairId == pairId,
                  let url = req.stagedUploadURL,
                  let size = req.stagedUploadSize,
                  let sha = req.stagedUploadSHA256 else { return nil }
            return (req.grantId, url, size, sha)
        }
        guard let info else {
            return .failure(RemoteFsHTTPError(code: .notFound, message: "Relay upload stream not found."))
        }
        guard let slotId = acquireStreamSlot(pairId: pairId, grantId: info.grantId) else {
            return .failure(RemoteFsHTTPError(code: .unavailable, message: "Maximum concurrent streams reached."))
        }
        do {
            let fh = try FileHandle(forReadingFrom: info.url)
            return .success(RemoteFsDownloadSession(
                grantId: info.grantId,
                pairId: pairId,
                totalBytes: info.size,
                sha256Hex: info.sha256,
                fileHandle: fh,
                isRevokedCheck: { [weak self] in
                    guard let self else { return true }
                    return self.lock.withLock { self.relayRequests[key] == nil }
                },
                onFinish: { [weak self] in
                    self?.releaseStreamSlot(slotId)
                }
            ))
        } catch {
            releaseStreamSlot(slotId)
            return .failure(RemoteFsHTTPError(code: .internal, message: "Unable to read staged upload stream."))
        }
    }

    // MARK: - Mac Caller Relay Dispatch

    public func dispatchRelayCommand(
        pairId: UUID,
        op: AndroidRemoteOp,
        grantId: UUID,
        path: [String] = [],
        query: String? = nil,
        cursor: String? = nil,
        limit: Int? = nil,
        maxSize: Int? = nil,
        overwrite: String? = nil,
        newName: String? = nil,
        expectedModifiedAtEpochMs: Int64? = nil,
        idempotencyKey: String? = nil,
        localUploadURL: URL? = nil,
        maxStreamBytes: Int64? = nil
    ) async -> Result<RelayWaitResult, RemoteFsHTTPError> {
        do {
            try LocalFolderGrantStore.validateRelativeSegments(path)
            if let newName { try LocalFolderGrantStore.validateRelativeSegments([newName]) }
        } catch let err as LocalGrantPathError {
            return .failure(mapGrantError(err))
        } catch {
            return .failure(RemoteFsHTTPError(code: .invalidRequest, message: "Invalid path."))
        }

        var stagedURL: URL?
        var stagedSize: Int64?
        var stagedSHA256: String?
        if let localUploadURL {
            do {
                let copyURL = stagingRoot.appendingPathComponent("relay_out_\(UUID().uuidString.lowercased()).part")
                try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
                try fileManager.copyItem(at: localUploadURL, to: copyURL)
                let vals = try copyURL.resourceValues(forKeys: [.fileSizeKey])
                stagedSize = Int64(vals.fileSize ?? 0)
                stagedSHA256 = try Self.streamedSHA256(for: copyURL)
                stagedURL = copyURL
            } catch {
                return .failure(RemoteFsHTTPError(code: .internal, message: "Unable to stage local file for upload."))
            }
        }

        let requestId = UUID().uuidString.lowercased()
        let isStreamOp = (op == .thumbnail || op == .download || op == .upload)
        let timeoutSec = isStreamOp ? RemoteFsProtocol.relayStreamStartTimeoutSeconds : RemoteFsProtocol.relayMetadataTimeoutSeconds
        let now = Date()
        let expiresAt = now.addingTimeInterval(RemoteFsProtocol.relayCommandTTLSeconds)
        let cmd = AndroidRemoteCommandDTO(
            requestId: requestId,
            op: op.rawValue,
            grantId: grantId.uuidString.lowercased(),
            path: path,
            query: query,
            cursor: cursor,
            limit: limit,
            maxSize: maxSize,
            overwrite: overwrite,
            newName: newName,
            expectedModifiedAtEpochMs: expectedModifiedAtEpochMs,
            idempotencyKey: idempotencyKey,
            expiresAtEpochMs: Int64(expiresAt.timeIntervalSince1970 * 1000),
            expectedSizeBytes: stagedSize,
            expectedSha256: stagedSHA256
        )

        return await withCheckedContinuation { cont in
            let queueErr: RemoteFsHTTPError? = lock.withLock {
                let activeForPair = relayRequests.values.filter { $0.pairId == pairId }.count
                guard activeForPair < RemoteFsProtocol.maxRelayQueuePerPair else {
                    return RemoteFsHTTPError(code: .rateLimited, message: "Too many queued phone browser requests.")
                }
                guard androidGrantsByPair[pairId]?.contains(where: { $0.grantId.caseInsensitiveCompare(grantId.uuidString) == .orderedSame }) == true else {
                    return RemoteFsHTTPError(code: .notFound, message: "Selected phone folder is no longer shared.")
                }
                relayRequests[requestId] = RelayPendingRequest(
                    command: cmd,
                    pairId: pairId,
                    grantId: grantId,
                    isStreamOp: isStreamOp,
                    maxStreamBytes: maxStreamBytes,
                    stagedUploadURL: stagedURL,
                    stagedUploadSize: stagedSize,
                    stagedUploadSHA256: stagedSHA256,
                    dispatched: false,
                    createdAt: now,
                    expiresAt: expiresAt,
                    continuation: cont
                )
                if var waiters = relayPollWaiters.removeValue(forKey: pairId), !waiters.isEmpty {
                    let claimed = claimPendingRelayCommandsLocked(for: pairId)
                    let waiter = waiters.removeFirst()
                    if !waiters.isEmpty { relayPollWaiters[pairId] = waiters }
                    waiter.resume(returning: claimed)
                }
                return nil
            }
            if let queueErr {
                if let stagedURL { try? fileManager.removeItem(at: stagedURL) }
                cont.resume(returning: .failure(queueErr))
                return
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSec) { [weak self] in
                guard let self else { return }
                let timedOut = self.lock.withLock { () -> CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>? in
                    guard let req = self.relayRequests.removeValue(forKey: requestId) else { return nil }
                    if let url = req.stagedUploadURL { try? self.fileManager.removeItem(at: url) }
                    return req.continuation
                }
                timedOut?.resume(returning: .failure(RemoteFsHTTPError(code: .unavailable, message: "Phone did not respond in time. Keep DroidBridge open on your phone.")))
            }
        }
    }

    // MARK: - Helpers

    private func claimPendingRelayCommands(for pairId: UUID) -> [AndroidRemoteCommandDTO] {
        lock.withLock { claimPendingRelayCommandsLocked(for: pairId) }
    }

    private func claimPendingRelayCommandsLocked(for pairId: UUID) -> [AndroidRemoteCommandDTO] {
        var result: [AndroidRemoteCommandDTO] = []
        for (key, var req) in relayRequests where req.pairId == pairId && !req.dispatched {
            req.dispatched = true
            relayRequests[key] = req
            result.append(req.command)
        }
        return result.sorted { ($0.expiresAtEpochMs ?? 0) < ($1.expiresAtEpochMs ?? 0) }
    }

    private func pruneExpiredRelayLocked() {
        let now = Date()
        var expired: [CheckedContinuation<Result<RelayWaitResult, RemoteFsHTTPError>, Never>] = []
        for (key, req) in relayRequests where req.expiresAt <= now {
            if let url = req.stagedUploadURL { try? fileManager.removeItem(at: url) }
            if let cont = req.continuation { expired.append(cont) }
            relayRequests.removeValue(forKey: key)
        }
        for cont in expired {
            cont.resume(returning: .failure(RemoteFsHTTPError(code: .unavailable, message: "Phone request timed out.")))
        }
    }

    private func parseQueryPathSegments(_ rawPath: String?) throws -> [String] {
        guard let rawPath, !rawPath.isEmpty else { return [] }
        if rawPath.hasPrefix("/") || rawPath.hasSuffix("/") || rawPath.contains("\\") || rawPath.contains("\0") {
            throw RemoteFsHTTPError(code: .invalidRequest, message: "Invalid relative path.")
        }
        let segs = rawPath.components(separatedBy: "/")
        do {
            try LocalFolderGrantStore.validateRelativeSegments(segs)
            return segs
        } catch let err as LocalGrantPathError {
            throw mapGrantError(err)
        }
    }

    private func makeEntryDTO(for url: URL, grant: LocalFolderGrantRecord, overrideName: String? = nil) -> RemoteEntryDTO? {
        let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .contentTypeKey])
        let isDir = vals?.isDirectory ?? false
        let size = isDir ? 0 : Int64(vals?.fileSize ?? 0)
        let modMs = Int64(((vals?.contentModificationDate ?? Date()).timeIntervalSince1970) * 1000)
        let mime: String? = isDir ? nil : (vals?.contentType?.preferredMIMEType ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType)
        let canWrite = grant.access == .readWrite
        let canDelete = canWrite && grant.allowDelete
        let hasThumb = !isDir && Self.supportsThumbnail(url: url, contentType: vals?.contentType)
        return RemoteEntryDTO(
            name: overrideName ?? url.lastPathComponent,
            kind: isDir ? "directory" : "file",
            sizeBytes: size,
            modifiedAtEpochMs: modMs,
            mimeType: mime,
            canRead: true,
            canWrite: canWrite,
            canDelete: canDelete,
            hasThumbnail: hasThumb
        )
    }

    private func modificationEpochMs(of url: URL) -> Int64? {
        guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return nil
        }
        return Int64(date.timeIntervalSince1970 * 1000)
    }

    private func mapGrantError(_ error: LocalGrantPathError) -> RemoteFsHTTPError {
        switch error {
        case .grantNotFound, .crossPairDenied:
            return RemoteFsHTTPError(code: .notFound, message: "Shared folder not found.")
        case .readOnlyDenied:
            return RemoteFsHTTPError(code: .denied, message: "Folder is shared as read-only.")
        case .deleteDenied:
            return RemoteFsHTTPError(code: .denied, message: "Delete permission is disabled for this folder.")
        case .notADirectory:
            return RemoteFsHTTPError(code: .notFound, message: "Folder is unavailable.")
        case .invalidRelativePath, .depthExceeded:
            return RemoteFsHTTPError(code: .invalidRequest, message: "Invalid relative path.")
        case .symlinkEscape:
            return RemoteFsHTTPError(code: .denied, message: "Path escapes authorized folder.")
        }
    }

    private func lookupIdempotency(key: String?, pairId: UUID, expectedFingerprint: String) -> (Int, Data)? {
        guard let key, !key.isEmpty else { return nil }
        let cacheKey = "\(pairId.uuidString.lowercased())|\(key)"
        let now = Date()
        return lock.withLock {
            idempotencyCache = idempotencyCache.filter { $0.value.expiresAt > now }
            guard let rec = idempotencyCache[cacheKey] else { return nil }
            if rec.fingerprint == expectedFingerprint {
                return (rec.status, rec.body)
            }
            return encodeErr(code: .conflict, message: "Idempotency key reused for a different operation.")
        }
    }

    private func storeIdempotency(key: String?, pairId: UUID, fingerprint: String, status: Int, body: Data) {
        guard let key, !key.isEmpty, status < 500 else { return }
        let cacheKey = "\(pairId.uuidString.lowercased())|\(key)"
        lock.withLock {
            idempotencyCache[cacheKey] = IdempotencyRecord(
                fingerprint: fingerprint,
                status: status,
                body: body,
                expiresAt: Date().addingTimeInterval(10 * 60)
            )
        }
    }

    private func encodeErr(_ err: RemoteFsHTTPError) -> (Int, Data) {
        encodeErr(code: err.code, message: err.message)
    }

    private func encodeErr(code: WiFiErrorCode, message: String) -> (Int, Data) {
        let dto = WiFiErrorResponseDTO(code: code, message: message)
        let data = (try? JSONEncoder().encode(dto)) ?? Data()
        return (code.defaultHTTPStatus, data)
    }

    private static func streamedSHA256(for url: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var hasher = SHA256()
        while let chunk = try fh.read(upToCount: WiFiProtocol.streamChunkSizeBytes), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func uniqueSiblingName(for fileName: String, inDirectory dir: URL, fileManager: FileManager) -> String {
        let ns = fileName as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? fileName : ns.deletingPathExtension
        var index = 1
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            if !fileManager.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
                return candidate
            }
            index += 1
        }
    }

    private static func supportsThumbnail(url: URL, contentType: UTType?) -> Bool {
        let resolved = contentType ?? UTType(filenameExtension: url.pathExtension)
        if let resolved, resolved.conforms(to: .image) || resolved.conforms(to: .pdf) {
            return true
        }
        let ext = url.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp", "pdf"].contains(ext)
    }

    private static func renderBoundedThumbnailJPEG(for url: URL, maxPixelSize: Int) -> Data? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf", let doc = PDFDocument(url: url), let page = doc.page(at: 0) {
            let img = page.thumbnail(of: NSSize(width: maxPixelSize, height: maxPixelSize), for: .mediaBox)
            guard let tiff = img.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78])
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImg, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
