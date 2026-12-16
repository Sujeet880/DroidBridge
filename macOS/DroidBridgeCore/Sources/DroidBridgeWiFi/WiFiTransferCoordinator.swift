import CryptoKit
import Foundation
import OSLog

public enum WiFiDuplicateStrategy: String, Equatable, Sendable {
    case keepBoth
    case failOnCollision
}

public struct WiFiPreparedSourceFile: Sendable {
    public let fileId: UUID
    public let sourceURL: URL
    public let relativePath: [String]
    public let sizeBytes: Int64
    public let sha256Hex: String
    public let snapshotModificationDate: Date?

    public var manifestEntry: WiFiManifestFileDTO {
        WiFiManifestFileDTO(
            fileId: fileId.uuidString.lowercased(),
            path: relativePath,
            sizeBytes: sizeBytes,
            sha256: sha256Hex
        )
    }
}

public struct WiFiTransferProgressSnapshot: Equatable, Sendable {
    public let transferId: UUID
    public let pairId: UUID
    public let direction: WiFiTransferDirection
    public let state: WiFiTransferState
    public let currentFileName: String
    public let completedFileCount: Int
    public let totalFileCount: Int
    public let bytesTransferred: Int64
    public let totalBytes: Int64
    public let verifiedFileIds: [String]
    public let lastPublishedFileURL: URL?
    public let publishedFilesCount: Int
    public let errorMessage: String?

    public init(
        transferId: UUID,
        pairId: UUID,
        direction: WiFiTransferDirection,
        state: WiFiTransferState,
        currentFileName: String,
        completedFileCount: Int,
        totalFileCount: Int,
        bytesTransferred: Int64,
        totalBytes: Int64,
        verifiedFileIds: [String],
        lastPublishedFileURL: URL? = nil,
        publishedFilesCount: Int = 0,
        errorMessage: String? = nil
    ) {
        self.transferId = transferId
        self.pairId = pairId
        self.direction = direction
        self.state = state
        self.currentFileName = currentFileName
        self.completedFileCount = completedFileCount
        self.totalFileCount = totalFileCount
        self.bytesTransferred = bytesTransferred
        self.totalBytes = totalBytes
        self.verifiedFileIds = verifiedFileIds
        self.lastPublishedFileURL = lastPublishedFileURL
        self.publishedFilesCount = publishedFilesCount
        self.errorMessage = errorMessage
    }
}

public struct IncomingWiFiTransferOffer: Identifiable, Equatable, Sendable {
    public var id: UUID { transferId }
    public let transferId: UUID
    public let pairId: UUID
    public let phoneName: String
    public let manifest: WiFiTransferManifestDTO
    public let totalBytes: Int64
    public let receivedAt: Date

    public init(
        transferId: UUID,
        pairId: UUID,
        phoneName: String,
        manifest: WiFiTransferManifestDTO,
        totalBytes: Int64,
        receivedAt: Date = Date()
    ) {
        self.transferId = transferId
        self.pairId = pairId
        self.phoneName = phoneName
        self.manifest = manifest
        self.totalBytes = totalBytes
        self.receivedAt = receivedAt
    }
}

public enum WiFiTransferHTTPOutcome: Sendable {
    case json(status: Int, body: Data)
    case error(status: Int, code: WiFiErrorCode, message: String)
}

public enum WiFiManifestBuildError: LocalizedError, Sendable {
    case emptySelection
    case tooManyFiles(Int)
    case depthExceeded(Int)
    case symlinkNotAllowed(String)
    case unreadableSource(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .emptySelection:
            return "Select at least one file or folder to send."
        case .tooManyFiles(let count):
            return "Selected items contain \(count) files, which exceeds the 1,000-file limit per wireless transfer."
        case .depthExceeded(let depth):
            return "Folder nesting depth (\(depth)) exceeds the 32-level wireless protocol limit."
        case .symlinkNotAllowed(let name):
            return "Symbolic links cannot be transferred over Wi-Fi (\(name))."
        case .unreadableSource(let name):
            return "Unable to read \"\(name)\" for transfer."
        case .cancelled:
            return "Transfer preparation was cancelled."
        }
    }
}

/// Precomputes immutable streaming manifests (`sizeBytes` + `sha256`) for local Mac files and folders
/// using bounded `128 KiB` reads (never loading entire files into RAM).
public enum WiFiFileManifestBuilder {
    public static func prepareOfferFiles(
        from roots: [URL],
        fileManager: FileManager = .default
    ) throws -> [WiFiPreparedSourceFile] {
        guard !roots.isEmpty else {
            throw WiFiManifestBuildError.emptySelection
        }

        var collected: [(url: URL, path: [String])] = []
        var usedTopNames = Set<String>()

        for root in roots {
            let rootName = root.lastPathComponent
            let resolvedTopName: String
            if usedTopNames.contains(rootName.lowercased()) {
                resolvedTopName = WiFiTransferCoordinator.resolveUniqueFilename(desired: rootName, existingLower: usedTopNames)
            } else {
                resolvedTopName = rootName
            }
            usedTopNames.insert(resolvedTopName.lowercased())
            try walkItem(
                url: root,
                relativePath: [resolvedTopName],
                fileManager: fileManager,
                into: &collected
            )
        }

        guard !collected.isEmpty else {
            throw WiFiManifestBuildError.emptySelection
        }
        guard collected.count <= WiFiProtocol.maxFilesPerBatch else {
            throw WiFiManifestBuildError.tooManyFiles(collected.count)
        }

        var results: [WiFiPreparedSourceFile] = []
        results.reserveCapacity(collected.count)
        for item in collected {
            try Task.checkCancellation()
            let (sizeBytes, shaHex, mtime) = try hashFileStreaming(at: item.url, fileManager: fileManager)
            results.append(WiFiPreparedSourceFile(
                fileId: UUID(),
                sourceURL: item.url,
                relativePath: item.path,
                sizeBytes: sizeBytes,
                sha256Hex: shaHex,
                snapshotModificationDate: mtime
            ))
        }
        return results
    }

    private static func walkItem(
        url: URL,
        relativePath: [String],
        fileManager: FileManager,
        into output: inout [(url: URL, path: [String])]
    ) throws {
        try Task.checkCancellation()
        guard relativePath.count <= WiFiProtocol.maxRelativeDepth else {
            throw WiFiManifestBuildError.depthExceeded(relativePath.count)
        }
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
        if values.isSymbolicLink == true {
            throw WiFiManifestBuildError.symlinkNotAllowed(url.lastPathComponent)
        }

        if values.isDirectory == true {
            let children = try fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            let sorted = children.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            for child in sorted {
                let nextPath = relativePath + [child.lastPathComponent]
                if output.count >= WiFiProtocol.maxFilesPerBatch {
                    throw WiFiManifestBuildError.tooManyFiles(output.count + 1)
                }
                try walkItem(url: child, relativePath: nextPath, fileManager: fileManager, into: &output)
            }
            return
        }

        guard values.isRegularFile == true else {
            throw WiFiManifestBuildError.unreadableSource(url.lastPathComponent)
        }
        if output.count >= WiFiProtocol.maxFilesPerBatch {
            throw WiFiManifestBuildError.tooManyFiles(output.count + 1)
        }
        output.append((url: url, path: relativePath))
    }

    private static func hashFileStreaming(at url: URL, fileManager: FileManager) throws -> (Int64, String, Date?) {
        let attrs = try fileManager.attributesOfItem(atPath: url.path)
        let mtime = attrs[.modificationDate] as? Date
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        var total: Int64 = 0
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: WiFiProtocol.streamChunkSizeBytes), !chunk.isEmpty else {
                break
            }
            hasher.update(data: chunk)
            total += Int64(chunk.count)
        }
        let digestHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (total, digestHex, mtime)
    }
}

public final class WiFiUploadStreamSession: @unchecked Sendable {
    public let transferId: String
    public let fileId: String
    public let expectedSizeBytes: Int64
    public let expectedSHA256: String
    public let relativePath: [String]
    public let stagingURL: URL

    private weak var coordinator: WiFiTransferCoordinator?
    private let fileHandle: FileHandle
    private var hasher = SHA256()
    private var bytesReceived: Int64 = 0
    private var closed = false
    private let lock = NSLock()
    private var aborted = false

    fileprivate init(
        transferId: String,
        fileId: String,
        expectedSizeBytes: Int64,
        expectedSHA256: String,
        relativePath: [String],
        stagingURL: URL,
        fileHandle: FileHandle,
        coordinator: WiFiTransferCoordinator
    ) {
        self.transferId = transferId
        self.fileId = fileId
        self.expectedSizeBytes = expectedSizeBytes
        self.expectedSHA256 = expectedSHA256
        self.relativePath = relativePath
        self.stagingURL = stagingURL
        self.fileHandle = fileHandle
        self.coordinator = coordinator
    }

    public func appendChunk(_ data: Data) -> WiFiErrorCode? {
        let result: (err: WiFiErrorCode?, received: Int64) = lock.withLock {
            if aborted || closed {
                return (.invalidState, bytesReceived)
            }
            if data.isEmpty {
                return (nil, bytesReceived)
            }
            let (next, overflow) = bytesReceived.addingReportingOverflow(Int64(data.count))
            if overflow || next > expectedSizeBytes {
                return (.integrityMismatch, bytesReceived)
            }
            do {
                try fileHandle.write(contentsOf: data)
            } catch {
                return (.insufficientStorage, bytesReceived)
            }
            hasher.update(data: data)
            bytesReceived = next
            return (nil, next)
        }
        if let err = result.err {
            return err
        }
        coordinator?.reportStreamProgress(transferId: transferId, fileId: fileId, inFlightBytes: result.received)
        return nil
    }

    public func finalize() -> WiFiTransferHTTPOutcome {
        let snapshot: (received: Int64, digestHex: String, aborted: Bool) = lock.withLock {
            guard !closed else {
                return (bytesReceived, "", true)
            }
            closed = true
            try? fileHandle.synchronize()
            try? fileHandle.close()
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            return (bytesReceived, digest, aborted)
        }
        guard let coordinator else {
            try? FileManager.default.removeItem(at: stagingURL)
            return .error(status: 500, code: .internal, message: "Transfer coordinator unavailable.")
        }
        return coordinator.completeUploadStream(
            session: self,
            bytesReceived: snapshot.received,
            computedSHA256: snapshot.digestHex,
            wasAborted: snapshot.aborted
        )
    }

    public func abort() {
        lock.withLock {
            aborted = true
            guard !closed else { return }
            closed = true
            try? fileHandle.close()
        }
        coordinator?.cleanupAbortedUploadStream(session: self)
    }

    func markExternallyAborted() {
        lock.withLock {
            aborted = true
        }
    }
}

public final class WiFiDownloadStreamSession: @unchecked Sendable {
    public let transferId: String
    public let fileId: String
    public let totalBytes: Int64
    private let sourceURL: URL
    private let expectedModificationDate: Date?
    private let fileHandle: FileHandle
    private weak var coordinator: WiFiTransferCoordinator?
    private var bytesSent: Int64 = 0
    private var closed = false
    private let lock = NSLock()

    fileprivate init(
        transferId: String,
        fileId: String,
        sourceURL: URL,
        totalBytes: Int64,
        expectedModificationDate: Date?,
        fileHandle: FileHandle,
        coordinator: WiFiTransferCoordinator
    ) {
        self.transferId = transferId
        self.fileId = fileId
        self.sourceURL = sourceURL
        self.totalBytes = totalBytes
        self.expectedModificationDate = expectedModificationDate
        self.fileHandle = fileHandle
        self.coordinator = coordinator
    }

    public func readNextChunk() -> Result<Data, WiFiErrorCode> {
        lock.lock()
        guard !closed else {
            lock.unlock()
            return .failure(.invalidState)
        }
        if bytesSent >= totalBytes {
            lock.unlock()
            return .success(Data())
        }
        // Detect source modification mid-stream per Protocol v1.0 §5
        if let expectedMtime = expectedModificationDate,
           let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path),
           let currentMtime = attrs[.modificationDate] as? Date,
           currentMtime != expectedMtime {
            lock.unlock()
            return .failure(.conflict)
        }
        let remaining = totalBytes - bytesSent
        let toRead = Int(min(Int64(WiFiProtocol.streamChunkSizeBytes), remaining))
        do {
            let chunk = try fileHandle.read(upToCount: toRead) ?? Data()
            if chunk.isEmpty && bytesSent < totalBytes {
                lock.unlock()
                return .failure(.conflict)
            }
            bytesSent += Int64(chunk.count)
            let sentSoFar = bytesSent
            lock.unlock()
            coordinator?.reportStreamProgress(transferId: transferId, fileId: fileId, inFlightBytes: sentSoFar)
            return .success(chunk)
        } catch {
            lock.unlock()
            return .failure(.internal)
        }
    }

    public func finish() {
        let shouldNotify: Bool = lock.withLock {
            guard !closed else { return false }
            closed = true
            try? fileHandle.close()
            return true
        }
        if shouldNotify {
            coordinator?.releaseDownloadStream(transferId: transferId, fileId: fileId, completedBytes: bytesSent)
        }
    }
}

/// Manages authenticated W2 wireless transfers, protocol bounds, staging/cleanup, collision-free publishing,
/// and bidirectional streaming coordination strictly isolated from USB/MTP.
public final class WiFiTransferCoordinator: @unchecked Sendable {
    private struct BatchRecord {
        let pairId: UUID
        let peerName: String
        var manifest: WiFiTransferManifestDTO
        var state: WiFiTransferState
        var verifiedFileIds: Set<String>
        var verifiedSizes: [String: Int64]
        var destinationDirectory: URL?
        var duplicateStrategy: WiFiDuplicateStrategy = .keepBoth
        var sourceFilesById: [String: WiFiPreparedSourceFile] = [:]
        var activeStreamFileId: String?
        var activeUploadSession: WiFiUploadStreamSession?
        var activeDownloadSession: WiFiDownloadStreamSession?
        var inFlightFileId: String?
        var inFlightBytes: Int64 = 0
        var publishedBytes: Int64 = 0
        var publishedFilesCount: Int = 0
        var lastPublishedURL: URL?
        var lastErrorMessage: String?
        var createdAt: Date
        var lastActivityAt: Date
    }

    private let stagingRootURL: URL
    private let fileManager: FileManager
    private let availableSpaceProvider: @Sendable (URL) -> Int64?
    private let nowProvider: @Sendable () -> Date
    private let lock = NSRecursiveLock()
    private let logger = Logger(subsystem: "com.droidbridge.macos", category: "WiFiTransfer")

    private var batches: [String: BatchRecord] = [:]

    public var onIncomingOffer: (@Sendable (IncomingWiFiTransferOffer) -> Void)?
    public var onTransferProgress: (@Sendable (WiFiTransferProgressSnapshot) -> Void)?

    public init(
        stagingRootURL: URL? = nil,
        fileManager: FileManager = .default,
        availableSpaceProvider: (@Sendable (URL) -> Int64?)? = nil,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileManager = fileManager
        if let stagingRootURL {
            self.stagingRootURL = stagingRootURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.stagingRootURL = appSupport
                .appendingPathComponent("DroidBridge", isDirectory: true)
                .appendingPathComponent("WiFiStaging", isDirectory: true)
        }
        self.availableSpaceProvider = availableSpaceProvider ?? { url in
            let target = FileManager.default.fileExists(atPath: url.path) ? url : url.deletingLastPathComponent()
            if let values = try? target.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
               let cap = values.volumeAvailableCapacityForImportantUsage {
                return cap
            }
            if let values = try? target.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
               let cap = values.volumeAvailableCapacity {
                return Int64(cap)
            }
            return nil
        }
        self.nowProvider = nowProvider
        cleanOrphanedStaging()
    }

    // MARK: - Mac -> Phone Offer Creation

    public func createOutgoingOffer(
        pairId: UUID,
        peerName: String,
        preparedFiles: [WiFiPreparedSourceFile]
    ) throws -> WiFiTransferManifestDTO {
        guard !preparedFiles.isEmpty else {
            throw WiFiManifestBuildError.emptySelection
        }
        let transferUUID = UUID()
        let transferKey = transferUUID.uuidString.lowercased()
        let manifest = WiFiTransferManifestDTO(
            v: WiFiProtocol.version,
            transferId: transferKey,
            direction: .macToPhone,
            files: preparedFiles.map(\.manifestEntry)
        )
        guard ProtocolValidation.validateManifest(manifest) else {
            throw WiFiManifestBuildError.tooManyFiles(preparedFiles.count)
        }

        let sourceMap = Dictionary(uniqueKeysWithValues: preparedFiles.map { ($0.fileId.uuidString.lowercased(), $0) })
        let now = nowProvider()

        let created = lock.withLock { () -> BatchRecord? in
            pruneExpiredLocked(now: now)
            guard activeCountForPairLocked(pairId) < WiFiProtocol.maxConcurrentBatchesPerPair,
                  activeCountTotalLocked() < WiFiProtocol.maxConcurrentBatchesPerMac else {
                return nil
            }
            let record = BatchRecord(
                pairId: pairId,
                peerName: peerName,
                manifest: manifest,
                state: .pending,
                verifiedFileIds: [],
                verifiedSizes: [:],
                destinationDirectory: nil,
                sourceFilesById: sourceMap,
                createdAt: now,
                lastActivityAt: now
            )
            batches[transferKey] = record
            return record
        }
        guard let record = created else {
            throw NSError(
                domain: "DroidBridgeWiFi",
                code: WiFiErrorCode.unavailable.defaultHTTPStatus,
                userInfo: [NSLocalizedDescriptionKey: "Too many concurrent wireless transfers are already active."]
            )
        }
        emitProgress(for: record)
        return manifest
    }

    // MARK: - HTTP Protocol Endpoints

    public func handleCreateTransfer(pairId: UUID, peerName: String, bodyData: Data) -> WiFiTransferHTTPOutcome {
        let manifest: WiFiTransferManifestDTO
        do {
            manifest = try StrictJSONCodec.decodeValidated(WiFiTransferManifestDTO.self, from: bodyData)
        } catch StrictJSONValidationError.payloadTooLarge {
            return .error(status: 413, code: .limitExceeded, message: "Manifest exceeds maximum 256 KiB payload size.")
        } catch StrictJSONValidationError.unsupportedVersion {
            return .error(status: 426, code: .versionUnsupported, message: "Unsupported protocol version.")
        } catch {
            return .error(status: 400, code: .invalidRequest, message: "Manifest failed schema validation.")
        }

        guard manifest.direction == .phoneToMac, ProtocolValidation.validateManifest(manifest) else {
            return .error(status: 400, code: .invalidRequest, message: "Transfer manifest validation failed.")
        }

        let transferKey = manifest.transferId.lowercased()
        let now = nowProvider()
        var totalBytes: Int64 = 0
        for f in manifest.files {
            let (next, overflow) = totalBytes.addingReportingOverflow(f.sizeBytes)
            if overflow {
                return .error(status: 413, code: .limitExceeded, message: "Total batch byte count overflows 64-bit bounds.")
            }
            totalBytes = next
        }

        enum CreateAction {
            case existing(BatchRecord)
            case created(BatchRecord)
            case foreignPair
            case conflict
            case limitUnavailable
        }

        // Verify staging storage capacity upfront
        try? fileManager.createDirectory(at: stagingRootURL, withIntermediateDirectories: true)
        if let avail = availableSpaceProvider(stagingRootURL), avail < totalBytes {
            return .error(status: 507, code: .insufficientStorage, message: "Insufficient free storage on Mac to receive this transfer.")
        }

        let action: CreateAction = lock.withLock {
            pruneExpiredLocked(now: now)
            if let existing = batches[transferKey] {
                if existing.pairId != pairId {
                    return .foreignPair
                }
                if existing.manifest == manifest {
                    return .existing(existing)
                }
                return .conflict
            }

            if activeCountForPairLocked(pairId) >= WiFiProtocol.maxConcurrentBatchesPerPair ||
                activeCountTotalLocked() >= WiFiProtocol.maxConcurrentBatchesPerMac {
                return .limitUnavailable
            }

            let record = BatchRecord(
                pairId: pairId,
                peerName: peerName,
                manifest: manifest,
                state: .pending,
                verifiedFileIds: [],
                verifiedSizes: [:],
                destinationDirectory: nil,
                createdAt: now,
                lastActivityAt: now
            )
            batches[transferKey] = record
            return .created(record)
        }

        switch action {
        case .foreignPair:
            return .error(status: 404, code: .notFound, message: "Transfer not found.")
        case .conflict:
            return .error(status: 409, code: .conflict, message: "A different manifest already exists for this transfer ID.")
        case .limitUnavailable:
            return .error(status: 503, code: .unavailable, message: "Maximum concurrent wireless transfers reached.")
        case .existing(let rec):
            return encodeJSONOutcome(status: 201, WiFiTransferStateResponseDTO(transferId: transferKey, state: rec.state))
        case .created(let rec):
            logger.notice("Incoming phone_to_mac offer transferId=\(transferKey, privacy: .public) files=\(manifest.files.count, privacy: .public)")
            let offer = IncomingWiFiTransferOffer(
                transferId: UUID(uuidString: transferKey)!,
                pairId: pairId,
                phoneName: peerName,
                manifest: manifest,
                totalBytes: totalBytes,
                receivedAt: now
            )
            onIncomingOffer?(offer)
            emitProgress(for: rec)
            return encodeJSONOutcome(status: 201, WiFiTransferStateResponseDTO(transferId: transferKey, state: .pending))
        }
    }

    public func handleListOffers(pairId: UUID) -> WiFiTransferHTTPOutcome {
        let now = nowProvider()
        let pendingOffers: [WiFiTransferStatusDTO] = lock.withLock {
            pruneExpiredLocked(now: now)
            return batches.values
                .filter { $0.pairId == pairId && $0.manifest.direction == .macToPhone && $0.state == .pending }
                .sorted { $0.createdAt < $1.createdAt }
                .map {
                    WiFiTransferStatusDTO(
                        manifest: $0.manifest,
                        state: $0.state,
                        verifiedFileIds: $0.verifiedFileIds.sorted()
                    )
                }
        }
        return encodeJSONOutcome(status: 200, WiFiOffersResponseDTO(offers: pendingOffers))
    }

    public func pendingOffersCount(for pairId: UUID) -> Int {
        let now = nowProvider()
        return lock.withLock {
            pruneExpiredLocked(now: now)
            return batches.values.filter {
                $0.pairId == pairId && $0.manifest.direction == .macToPhone && $0.state == .pending
            }.count
        }
    }

    public func handleGetStatus(pairId: UUID, transferId: String) -> WiFiTransferHTTPOutcome {
        let key = transferId.lowercased()
        guard ProtocolValidation.isValidUUID(key) else {
            return .error(status: 400, code: .invalidRequest, message: "Invalid transfer ID.")
        }
        let now = nowProvider()
        let found: BatchRecord? = lock.withLock {
            pruneExpiredLocked(now: now)
            guard let rec = batches[key], rec.pairId == pairId else { return nil }
            return rec
        }
        guard let rec = found else {
            return .error(status: 404, code: .notFound, message: "Transfer not found.")
        }
        let dto = WiFiTransferStatusDTO(
            manifest: rec.manifest,
            state: rec.state,
            verifiedFileIds: rec.verifiedFileIds.sorted()
        )
        return encodeJSONOutcome(status: 200, dto)
    }

    public func handleDecision(pairId: UUID, transferId: String, bodyData: Data) -> WiFiTransferHTTPOutcome {
        let key = transferId.lowercased()
        guard ProtocolValidation.isValidUUID(key) else {
            return .error(status: 400, code: .invalidRequest, message: "Invalid transfer ID.")
        }
        let req: WiFiTransferDecisionRequestDTO
        do {
            req = try StrictJSONCodec.decodeValidated(WiFiTransferDecisionRequestDTO.self, from: bodyData)
        } catch StrictJSONValidationError.payloadTooLarge {
            return .error(status: 413, code: .limitExceeded, message: "Request exceeds limit.")
        } catch StrictJSONValidationError.unsupportedVersion {
            return .error(status: 426, code: .versionUnsupported, message: "Unsupported protocol version.")
        } catch {
            return .error(status: 400, code: .invalidRequest, message: "Invalid decision request.")
        }

        let now = nowProvider()
        enum DecisionOutcome {
            case ok(BatchRecord)
            case notFound
            case wrongDirection
            case expired
            case conflict
            case invalidState
        }

        let outcome: DecisionOutcome = lock.withLock {
            pruneExpiredLocked(now: now)
            guard var rec = batches[key], rec.pairId == pairId else { return .notFound }
            guard rec.manifest.direction == .macToPhone else { return .wrongDirection }

            switch rec.state {
            case .expired:
                return .expired
            case .pending:
                rec.state = req.accept ? .accepted : .rejected
                rec.lastActivityAt = now
                batches[key] = rec
                return .ok(rec)
            case .accepted, .transferring:
                return req.accept ? .ok(rec) : .conflict
            case .rejected:
                return req.accept ? .conflict : .ok(rec)
            case .completed, .cancelled, .failed:
                return .invalidState
            }
        }

        switch outcome {
        case .notFound:
            return .error(status: 404, code: .notFound, message: "Transfer not found.")
        case .wrongDirection:
            return .error(status: 409, code: .invalidState, message: "Only Mac-to-phone offers accept remote decisions.")
        case .expired:
            return .error(status: 410, code: .expired, message: "Transfer offer has expired.")
        case .conflict:
            return .error(status: 409, code: .conflict, message: "A conflicting decision was already recorded for this transfer.")
        case .invalidState:
            return .error(status: 409, code: .invalidState, message: "Transfer is already in a terminal state.")
        case .ok(let rec):
            emitProgress(for: rec)
            return encodeJSONOutcome(status: 200, WiFiTransferStateResponseDTO(transferId: key, state: rec.state))
        }
    }

    public func resolveIncomingOffer(
        transferId: UUID,
        accept: Bool,
        destinationDirectory: URL?,
        duplicateStrategy: WiFiDuplicateStrategy = .keepBoth
    ) -> Result<WiFiTransferState, NSError> {
        let key = transferId.uuidString.lowercased()
        let now = nowProvider()
        var updatedRecord: BatchRecord?

        if accept {
            guard let dest = destinationDirectory else {
                return .failure(NSError(domain: "DroidBridgeWiFi", code: 400, userInfo: [NSLocalizedDescriptionKey: "Select a Mac destination folder."]))
            }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: dest.path, isDirectory: &isDir), isDir.boolValue,
                  fileManager.isWritableFile(atPath: dest.path) else {
                return .failure(NSError(domain: "DroidBridgeWiFi", code: 403, userInfo: [NSLocalizedDescriptionKey: "Selected Mac destination folder is not writable."]))
            }
            let totalNeeded: Int64 = lock.withLock {
                batches[key]?.manifest.files.reduce(0) { $0 + $1.sizeBytes } ?? 0
            }
            if let avail = availableSpaceProvider(dest), avail < totalNeeded {
                return .failure(NSError(domain: "DroidBridgeWiFi", code: 507, userInfo: [NSLocalizedDescriptionKey: "Not enough free disk space in the selected destination folder."]))
            }
        }

        let err: NSError? = lock.withLock {
            pruneExpiredLocked(now: now)
            guard var rec = batches[key] else {
                return NSError(domain: "DroidBridgeWiFi", code: 404, userInfo: [NSLocalizedDescriptionKey: "Transfer offer no longer exists."])
            }
            guard rec.manifest.direction == .phoneToMac, rec.state == .pending else {
                return NSError(domain: "DroidBridgeWiFi", code: 409, userInfo: [NSLocalizedDescriptionKey: "Transfer offer is no longer pending."])
            }
            if accept {
                rec.state = .accepted
                rec.destinationDirectory = destinationDirectory
                rec.duplicateStrategy = duplicateStrategy
            } else {
                rec.state = .rejected
            }
            rec.lastActivityAt = now
            batches[key] = rec
            updatedRecord = rec
            return nil
        }
        if let err {
            return .failure(err)
        }
        if let rec = updatedRecord {
            emitProgress(for: rec)
            return .success(rec.state)
        }
        return .failure(NSError(domain: "DroidBridgeWiFi", code: 500, userInfo: nil))
    }

    // MARK: - Streaming Upload (`PUT /v1/transfers/{id}/files/{fileId}`)

    public func beginUploadStream(
        pairId: UUID,
        transferId: String,
        fileId: String,
        declaredContentLength: Int64?
    ) -> Result<WiFiUploadStreamSession, WiFiTransferHTTPOutcomeError> {
        let tKey = transferId.lowercased()
        let fKey = fileId.lowercased()
        guard ProtocolValidation.isValidUUID(tKey), ProtocolValidation.isValidUUID(fKey) else {
            return .failure(WiFiTransferHTTPOutcomeError(status: 400, code: .invalidRequest, message: "Invalid transfer or file identifier."))
        }
        guard let contentLen = declaredContentLength, contentLen >= 0 else {
            return .failure(WiFiTransferHTTPOutcomeError(status: 400, code: .invalidRequest, message: "Exact Content-Length header is required."))
        }

        let now = nowProvider()
        var targetFile: WiFiManifestFileDTO?
        var destDir: URL?

        let precheckError: WiFiTransferHTTPOutcomeError? = lock.withLock {
            pruneExpiredLocked(now: now)
            guard var rec = batches[tKey], rec.pairId == pairId else {
                return WiFiTransferHTTPOutcomeError(status: 404, code: .notFound, message: "Transfer not found.")
            }
            if rec.state == .expired {
                return WiFiTransferHTTPOutcomeError(status: 410, code: .expired, message: "Transfer has expired.")
            }
            guard rec.manifest.direction == .phoneToMac else {
                return WiFiTransferHTTPOutcomeError(status: 409, code: .invalidState, message: "File upload is only valid for phone-to-Mac transfers.")
            }
            guard rec.state == .accepted || rec.state == .transferring else {
                return WiFiTransferHTTPOutcomeError(status: 409, code: .invalidState, message: "Transfer is not ready for file uploads.")
            }
            guard let mf = rec.manifest.files.first(where: { $0.fileId.lowercased() == fKey }) else {
                return WiFiTransferHTTPOutcomeError(status: 404, code: .notFound, message: "File ID does not belong to this transfer.")
            }
            if rec.verifiedFileIds.contains(fKey) {
                return WiFiTransferHTTPOutcomeError(status: 409, code: .invalidState, message: "File has already been verified.")
            }
            if rec.activeStreamFileId != nil {
                return WiFiTransferHTTPOutcomeError(status: 409, code: .conflict, message: "Only one active file stream per batch is allowed.")
            }
            guard contentLen == mf.sizeBytes else {
                return WiFiTransferHTTPOutcomeError(status: 422, code: .integrityMismatch, message: "Content-Length does not match manifest size.")
            }
            guard let destination = rec.destinationDirectory else {
                return WiFiTransferHTTPOutcomeError(status: 409, code: .invalidState, message: "Destination folder not yet authorized.")
            }
            targetFile = mf
            destDir = destination
            rec.activeStreamFileId = fKey
            rec.inFlightFileId = fKey
            rec.inFlightBytes = 0
            rec.state = .transferring
            rec.lastActivityAt = now
            batches[tKey] = rec
            return nil
        }

        if let precheckError {
            return .failure(precheckError)
        }
        guard let mf = targetFile, let destination = destDir else {
            return .failure(WiFiTransferHTTPOutcomeError(status: 500, code: .internal, message: "Unable to initialize upload stream."))
        }

        if let avail = availableSpaceProvider(destination), avail < mf.sizeBytes {
            releaseStreamSlotOnly(transferId: tKey, fileId: fKey)
            return .failure(WiFiTransferHTTPOutcomeError(status: 507, code: .insufficientStorage, message: "Insufficient storage space at destination."))
        }
        if let stageAvail = availableSpaceProvider(stagingRootURL), stageAvail < mf.sizeBytes {
            releaseStreamSlotOnly(transferId: tKey, fileId: fKey)
            return .failure(WiFiTransferHTTPOutcomeError(status: 507, code: .insufficientStorage, message: "Insufficient temporary staging space."))
        }

        let batchStagingDir = stagingRootURL.appendingPathComponent(tKey, isDirectory: true)
        let partURL = batchStagingDir.appendingPathComponent("\(fKey).part", isDirectory: false)
        do {
            try fileManager.createDirectory(at: batchStagingDir, withIntermediateDirectories: true)
            _ = fileManager.createFile(atPath: partURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
            let handle = try FileHandle(forWritingTo: partURL)
            let session = WiFiUploadStreamSession(
                transferId: tKey,
                fileId: fKey,
                expectedSizeBytes: mf.sizeBytes,
                expectedSHA256: mf.sha256,
                relativePath: mf.path,
                stagingURL: partURL,
                fileHandle: handle,
                coordinator: self
            )
            let snapshotRec: BatchRecord? = lock.withLock {
                guard var rec = batches[tKey] else { return nil }
                rec.activeUploadSession = session
                batches[tKey] = rec
                return rec
            }
            if let snapshotRec {
                emitProgress(for: snapshotRec)
            }
            return .success(session)
        } catch {
            try? fileManager.removeItem(at: partURL)
            releaseStreamSlotOnly(transferId: tKey, fileId: fKey)
            return .failure(WiFiTransferHTTPOutcomeError(status: 500, code: .internal, message: "Unable to create staged upload file."))
        }
    }

    fileprivate func completeUploadStream(
        session: WiFiUploadStreamSession,
        bytesReceived: Int64,
        computedSHA256: String,
        wasAborted: Bool
    ) -> WiFiTransferHTTPOutcome {
        defer { try? fileManager.removeItem(at: session.stagingURL) }

        if wasAborted {
            releaseStreamSlotOnly(transferId: session.transferId, fileId: session.fileId)
            return .error(status: 409, code: .invalidState, message: "Upload stream was interrupted or cancelled.")
        }

        guard bytesReceived == session.expectedSizeBytes,
              ConstantTime.equals(computedSHA256, session.expectedSHA256) else {
            releaseStreamSlotOnly(transferId: session.transferId, fileId: session.fileId)
            return .error(status: 422, code: .integrityMismatch, message: "Uploaded file integrity verification failed.")
        }

        let context: (destDir: URL, strategy: WiFiDuplicateStrategy, state: WiFiTransferState)? = lock.withLock {
            guard let rec = batches[session.transferId],
                  let dir = rec.destinationDirectory else {
                return nil
            }
            return (dir, rec.duplicateStrategy, rec.state)
        }
        guard let ctx = context, ctx.state == .transferring || ctx.state == .accepted else {
            releaseStreamSlotOnly(transferId: session.transferId, fileId: session.fileId)
            return .error(status: 409, code: .invalidState, message: "Transfer is no longer active.")
        }

        // Publish safely without symlinks or silent overwrites
        do {
            let finalURL = try publishStagedFileSafely(
                from: session.stagingURL,
                relativePath: session.relativePath,
                destinationRoot: ctx.destDir,
                duplicateStrategy: ctx.strategy
            )

            let updated: BatchRecord? = lock.withLock {
                guard var rec = batches[session.transferId] else { return nil }
                rec.activeStreamFileId = nil
                rec.activeUploadSession = nil
                rec.inFlightFileId = nil
                rec.inFlightBytes = 0
                rec.verifiedFileIds.insert(session.fileId)
                rec.verifiedSizes[session.fileId] = bytesReceived
                rec.publishedBytes += bytesReceived
                rec.publishedFilesCount += 1
                rec.lastPublishedURL = finalURL
                rec.lastActivityAt = nowProvider()
                batches[session.transferId] = rec
                return rec
            }
            if let updated {
                emitProgress(for: updated)
            }
            logger.notice("Verified & published upload fileId=\(session.fileId, privacy: .public) bytes=\(bytesReceived, privacy: .public)")
            return encodeJSONOutcome(status: 200, WiFiFileVerifiedResponseDTO(fileId: session.fileId, verified: true))
        } catch let publishErr as NSError where publishErr.code == 409 {
            releaseStreamSlotOnly(transferId: session.transferId, fileId: session.fileId)
            return .error(status: 409, code: .conflict, message: "Destination file already exists.")
        } catch {
            releaseStreamSlotOnly(transferId: session.transferId, fileId: session.fileId)
            return .error(status: 500, code: .internal, message: "Unable to publish verified file.")
        }
    }

    fileprivate func cleanupAbortedUploadStream(session: WiFiUploadStreamSession) {
        try? fileManager.removeItem(at: session.stagingURL)
        releaseStreamSlotOnly(transferId: session.transferId, fileId: session.fileId)
    }

    // MARK: - Streaming Download (`GET /v1/transfers/{id}/files/{fileId}`)

    public func beginDownloadStream(
        pairId: UUID,
        transferId: String,
        fileId: String
    ) -> Result<WiFiDownloadStreamSession, WiFiTransferHTTPOutcomeError> {
        let tKey = transferId.lowercased()
        let fKey = fileId.lowercased()
        guard ProtocolValidation.isValidUUID(tKey), ProtocolValidation.isValidUUID(fKey) else {
            return .failure(WiFiTransferHTTPOutcomeError(status: 400, code: .invalidRequest, message: "Invalid transfer or file identifier."))
        }

        let now = nowProvider()
        var preparedFile: WiFiPreparedSourceFile?

        let precheckError: WiFiTransferHTTPOutcomeError? = lock.withLock {
            pruneExpiredLocked(now: now)
            guard var rec = batches[tKey], rec.pairId == pairId else {
                return WiFiTransferHTTPOutcomeError(status: 404, code: .notFound, message: "Transfer not found.")
            }
            if rec.state == .expired {
                return WiFiTransferHTTPOutcomeError(status: 410, code: .expired, message: "Transfer has expired.")
            }
            guard rec.manifest.direction == .macToPhone else {
                return WiFiTransferHTTPOutcomeError(status: 409, code: .invalidState, message: "File download is only valid for Mac-to-phone transfers.")
            }
            guard rec.state == .accepted || rec.state == .transferring else {
                return WiFiTransferHTTPOutcomeError(status: 409, code: .invalidState, message: "Transfer is not ready for file downloads.")
            }
            guard let source = rec.sourceFilesById[fKey] else {
                return WiFiTransferHTTPOutcomeError(status: 404, code: .notFound, message: "File ID does not belong to this transfer.")
            }
            if rec.activeStreamFileId != nil {
                return WiFiTransferHTTPOutcomeError(status: 409, code: .conflict, message: "Only one active file stream per batch is allowed.")
            }
            preparedFile = source
            rec.activeStreamFileId = fKey
            rec.inFlightFileId = fKey
            rec.inFlightBytes = 0
            rec.state = .transferring
            rec.lastActivityAt = now
            batches[tKey] = rec
            return nil
        }

        if let precheckError {
            return .failure(precheckError)
        }
        guard let source = preparedFile else {
            return .failure(WiFiTransferHTTPOutcomeError(status: 500, code: .internal, message: "Source file unavailable."))
        }

        // Verify source file did not become a symlink or change size before download begins (§5)
        do {
            let rv = try source.sourceURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            guard rv.isSymbolicLink != true, rv.isRegularFile == true else {
                releaseStreamSlotOnly(transferId: tKey, fileId: fKey)
                return .failure(WiFiTransferHTTPOutcomeError(status: 409, code: .conflict, message: "Source file is no longer accessible."))
            }
            if Int64(rv.fileSize ?? -1) != source.sizeBytes {
                releaseStreamSlotOnly(transferId: tKey, fileId: fKey)
                return .failure(WiFiTransferHTTPOutcomeError(status: 409, code: .conflict, message: "Source file changed since manifest creation."))
            }
            let handle = try FileHandle(forReadingFrom: source.sourceURL)
            let session = WiFiDownloadStreamSession(
                transferId: tKey,
                fileId: fKey,
                sourceURL: source.sourceURL,
                totalBytes: source.sizeBytes,
                expectedModificationDate: source.snapshotModificationDate,
                fileHandle: handle,
                coordinator: self
            )
            let updated: BatchRecord? = lock.withLock {
                guard var rec = batches[tKey] else { return nil }
                rec.activeDownloadSession = session
                batches[tKey] = rec
                return rec
            }
            if let updated {
                emitProgress(for: updated)
            }
            return .success(session)
        } catch {
            releaseStreamSlotOnly(transferId: tKey, fileId: fKey)
            return .failure(WiFiTransferHTTPOutcomeError(status: 500, code: .internal, message: "Unable to open source file for streaming."))
        }
    }

    fileprivate func releaseDownloadStream(transferId: String, fileId: String, completedBytes: Int64) {
        let updated: BatchRecord? = lock.withLock {
            guard var rec = batches[transferId] else { return nil }
            if rec.activeStreamFileId == fileId {
                rec.activeStreamFileId = nil
                rec.activeDownloadSession = nil
                rec.inFlightFileId = nil
                rec.inFlightBytes = 0
                rec.lastActivityAt = nowProvider()
                batches[transferId] = rec
            }
            return rec
        }
        if let updated {
            emitProgress(for: updated)
        }
    }

    // MARK: - Download Receipt, Completion, Cancellation & Failure

    public func handleDownloadReceipt(pairId: UUID, transferId: String, fileId: String, bodyData: Data) -> WiFiTransferHTTPOutcome {
        let tKey = transferId.lowercased()
        let fKey = fileId.lowercased()
        guard ProtocolValidation.isValidUUID(tKey), ProtocolValidation.isValidUUID(fKey) else {
            return .error(status: 400, code: .invalidRequest, message: "Invalid transfer or file ID.")
        }
        let req: WiFiDownloadReceiptRequestDTO
        do {
            req = try StrictJSONCodec.decodeValidated(WiFiDownloadReceiptRequestDTO.self, from: bodyData)
        } catch StrictJSONValidationError.payloadTooLarge {
            return .error(status: 413, code: .limitExceeded, message: "Receipt payload too large.")
        } catch StrictJSONValidationError.unsupportedVersion {
            return .error(status: 426, code: .versionUnsupported, message: "Unsupported protocol version.")
        } catch {
            return .error(status: 400, code: .invalidRequest, message: "Invalid receipt payload.")
        }

        guard req.sizeBytes >= 0, ProtocolValidation.isValidHexSHA256(req.sha256) else {
            return .error(status: 400, code: .invalidRequest, message: "Invalid receipt digest or size.")
        }

        let now = nowProvider()
        enum ReceiptResult {
            case ok(BatchRecord)
            case notFound
            case expired
            case wrongDirection
            case invalidState
            case integrityMismatch
        }

        let result: ReceiptResult = lock.withLock {
            pruneExpiredLocked(now: now)
            guard var rec = batches[tKey], rec.pairId == pairId else { return .notFound }
            if rec.state == .expired { return .expired }
            guard rec.manifest.direction == .macToPhone else { return .wrongDirection }
            guard let mf = rec.manifest.files.first(where: { $0.fileId.lowercased() == fKey }) else { return .notFound }

            if rec.verifiedFileIds.contains(fKey) {
                let matches = (req.sizeBytes == mf.sizeBytes && ConstantTime.equals(req.sha256, mf.sha256))
                return matches ? .ok(rec) : .integrityMismatch
            }

            guard rec.state == .accepted || rec.state == .transferring else { return .invalidState }
            guard req.sizeBytes == mf.sizeBytes, ConstantTime.equals(req.sha256, mf.sha256) else {
                return .integrityMismatch
            }

            rec.verifiedFileIds.insert(fKey)
            rec.verifiedSizes[fKey] = mf.sizeBytes
            rec.publishedBytes += mf.sizeBytes
            rec.publishedFilesCount += 1
            rec.lastActivityAt = now
            batches[tKey] = rec
            return .ok(rec)
        }

        switch result {
        case .notFound:
            return .error(status: 404, code: .notFound, message: "Transfer or file not found.")
        case .expired:
            return .error(status: 410, code: .expired, message: "Transfer has expired.")
        case .wrongDirection:
            return .error(status: 409, code: .invalidState, message: "Receipts apply only to Mac-to-phone downloads.")
        case .invalidState:
            return .error(status: 409, code: .invalidState, message: "Transfer is not active.")
        case .integrityMismatch:
            return .error(status: 422, code: .integrityMismatch, message: "File integrity verification failed.")
        case .ok(let rec):
            emitProgress(for: rec)
            return encodeJSONOutcome(status: 200, WiFiFileVerifiedResponseDTO(fileId: fKey, verified: true))
        }
    }

    public func handleComplete(pairId: UUID, transferId: String) -> WiFiTransferHTTPOutcome {
        let key = transferId.lowercased()
        guard ProtocolValidation.isValidUUID(key) else {
            return .error(status: 400, code: .invalidRequest, message: "Invalid transfer ID.")
        }
        let now = nowProvider()
        enum CompleteOutcome {
            case ok(BatchRecord)
            case notFound
            case expired
            case invalidState(String)
        }

        let outcome: CompleteOutcome = lock.withLock {
            pruneExpiredLocked(now: now)
            guard var rec = batches[key], rec.pairId == pairId else { return .notFound }
            if rec.state == .expired { return .expired }
            if rec.state == .completed { return .ok(rec) }
            guard rec.state == .accepted || rec.state == .transferring else {
                return .invalidState("Transfer is in terminal state \(rec.state.rawValue).")
            }
            let expectedIDs = Set(rec.manifest.files.map { $0.fileId.lowercased() })
            guard rec.verifiedFileIds == expectedIDs else {
                return .invalidState("All files must be verified before completion.")
            }
            rec.state = .completed
            rec.inFlightFileId = nil
            rec.inFlightBytes = 0
            rec.lastActivityAt = now
            batches[key] = rec
            return .ok(rec)
        }

        switch outcome {
        case .notFound:
            return .error(status: 404, code: .notFound, message: "Transfer not found.")
        case .expired:
            return .error(status: 410, code: .expired, message: "Transfer has expired.")
        case .invalidState(let msg):
            return .error(status: 409, code: .invalidState, message: msg)
        case .ok(let rec):
            try? fileManager.removeItem(at: stagingRootURL.appendingPathComponent(key, isDirectory: true))
            emitProgress(for: rec)
            logger.notice("Transfer completed transferId=\(key, privacy: .public)")
            return encodeJSONOutcome(status: 200, WiFiTransferStateResponseDTO(transferId: key, state: .completed))
        }
    }

    public func handleCancel(pairId: UUID?, transferId: String) -> WiFiTransferHTTPOutcome {
        let key = transferId.lowercased()
        guard ProtocolValidation.isValidUUID(key) else {
            return .error(status: 400, code: .invalidRequest, message: "Invalid transfer ID.")
        }
        let now = nowProvider()
        enum CancelOutcome {
            case ok(BatchRecord, WiFiUploadStreamSession?)
            case notFound
            case invalidState
        }

        let outcome: CancelOutcome = lock.withLock {
            pruneExpiredLocked(now: now)
            guard var rec = batches[key], (pairId == nil || rec.pairId == pairId) else { return .notFound }
            if rec.state == .cancelled { return .ok(rec, nil) }
            if rec.state.isTerminal { return .invalidState }

            let upload = rec.activeUploadSession
            upload?.markExternallyAborted()
            rec.state = .cancelled
            rec.activeStreamFileId = nil
            rec.activeUploadSession = nil
            rec.activeDownloadSession = nil
            rec.inFlightFileId = nil
            rec.inFlightBytes = 0
            rec.lastErrorMessage = "Cancelled"
            rec.lastActivityAt = now
            batches[key] = rec
            return .ok(rec, upload)
        }

        switch outcome {
        case .notFound:
            return .error(status: 404, code: .notFound, message: "Transfer not found.")
        case .invalidState:
            return .error(status: 409, code: .invalidState, message: "Transfer has already finished and cannot be cancelled.")
        case .ok(let rec, let activeUpload):
            activeUpload?.abort()
            try? fileManager.removeItem(at: stagingRootURL.appendingPathComponent(key, isDirectory: true))
            emitProgress(for: rec)
            logger.notice("Transfer cancelled transferId=\(key, privacy: .public) preservedVerified=\(rec.verifiedFileIds.count, privacy: .public)")
            return encodeJSONOutcome(status: 200, WiFiTransferStateResponseDTO(transferId: key, state: .cancelled))
        }
    }

    public func handleFail(pairId: UUID, transferId: String, bodyData: Data) -> WiFiTransferHTTPOutcome {
        let key = transferId.lowercased()
        guard ProtocolValidation.isValidUUID(key) else {
            return .error(status: 400, code: .invalidRequest, message: "Invalid transfer ID.")
        }
        let req: WiFiTransferFailRequestDTO
        do {
            req = try StrictJSONCodec.decodeValidated(WiFiTransferFailRequestDTO.self, from: bodyData)
        } catch StrictJSONValidationError.payloadTooLarge {
            return .error(status: 413, code: .limitExceeded, message: "Failure report payload too large.")
        } catch StrictJSONValidationError.unsupportedVersion {
            return .error(status: 426, code: .versionUnsupported, message: "Unsupported protocol version.")
        } catch {
            return .error(status: 400, code: .invalidRequest, message: "Invalid failure payload.")
        }

        let now = nowProvider()
        enum FailOutcome {
            case ok(BatchRecord, WiFiUploadStreamSession?)
            case notFound
            case invalidState
        }

        let outcome: FailOutcome = lock.withLock {
            pruneExpiredLocked(now: now)
            guard var rec = batches[key], rec.pairId == pairId else { return .notFound }
            if rec.state == .failed { return .ok(rec, nil) }
            if rec.state.isTerminal { return .invalidState }

            let upload = rec.activeUploadSession
            upload?.markExternallyAborted()
            rec.state = .failed
            rec.activeStreamFileId = nil
            rec.activeUploadSession = nil
            rec.activeDownloadSession = nil
            rec.inFlightFileId = nil
            rec.inFlightBytes = 0
            rec.lastErrorMessage = req.message ?? "Transfer failed on connected device."
            rec.lastActivityAt = now
            batches[key] = rec
            return .ok(rec, upload)
        }

        switch outcome {
        case .notFound:
            return .error(status: 404, code: .notFound, message: "Transfer not found.")
        case .invalidState:
            return .error(status: 409, code: .invalidState, message: "Transfer is already in a terminal state.")
        case .ok(let rec, let activeUpload):
            activeUpload?.abort()
            try? fileManager.removeItem(at: stagingRootURL.appendingPathComponent(key, isDirectory: true))
            emitProgress(for: rec)
            return encodeJSONOutcome(status: 200, WiFiTransferStateResponseDTO(transferId: key, state: .failed))
        }
    }

    public func isTransferCancelled(_ transferId: String) -> Bool {
        lock.withLock {
            guard let rec = batches[transferId.lowercased()] else { return false }
            return rec.state == .cancelled || rec.state == .failed || rec.state == .expired || rec.state == .rejected
        }
    }

    public func expireIdleBatchesIfNeeded() {
        let now = nowProvider()
        lock.withLock {
            pruneExpiredLocked(now: now)
        }
    }

    public func cancelAllActiveTransfers() {
        let activeKeys: [String] = lock.withLock {
            batches.values
                .filter { $0.state.isActiveForConcurrencyLimit }
                .map { $0.manifest.transferId.lowercased() }
        }
        for key in activeKeys {
            _ = handleCancel(pairId: nil, transferId: key)
        }
    }

    // MARK: - Helpers

    fileprivate func reportStreamProgress(transferId: String, fileId: String, inFlightBytes: Int64) {
        let recSnapshot: BatchRecord? = lock.withLock {
            guard var rec = batches[transferId], !rec.state.isTerminal else { return nil }
            rec.inFlightFileId = fileId
            rec.inFlightBytes = inFlightBytes
            rec.lastActivityAt = nowProvider()
            batches[transferId] = rec
            return rec
        }
        if let recSnapshot {
            emitProgress(for: recSnapshot)
        }
    }

    private func releaseStreamSlotOnly(transferId: String, fileId: String) {
        let updated: BatchRecord? = lock.withLock {
            guard var rec = batches[transferId] else { return nil }
            if rec.activeStreamFileId == fileId {
                rec.activeStreamFileId = nil
                rec.activeUploadSession = nil
                rec.inFlightFileId = nil
                rec.inFlightBytes = 0
                rec.lastActivityAt = nowProvider()
                batches[transferId] = rec
            }
            return rec
        }
        if let updated {
            emitProgress(for: updated)
        }
    }

    private func publishStagedFileSafely(
        from stagingURL: URL,
        relativePath: [String],
        destinationRoot: URL,
        duplicateStrategy: WiFiDuplicateStrategy
    ) throws -> URL {
        guard ProtocolValidation.isValidRelativePath(relativePath) else {
            throw NSError(domain: "DroidBridgeWiFi", code: 400, userInfo: nil)
        }
        let canonicalRoot = destinationRoot.resolvingSymlinksInPath()
        var currentDir = canonicalRoot

        // Walk/create parent subdirectories verifying zero symlink escapes
        for folder in relativePath.dropLast() {
            currentDir = currentDir.appendingPathComponent(folder, isDirectory: true)
            if fileManager.fileExists(atPath: currentDir.path) {
                let rv = try currentDir.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                guard rv.isSymbolicLink != true, rv.isDirectory == true else {
                    throw NSError(domain: "DroidBridgeWiFi", code: 400, userInfo: [NSLocalizedDescriptionKey: "Destination contains an unsafe symbolic link."])
                }
            } else {
                try fileManager.createDirectory(at: currentDir, withIntermediateDirectories: false)
            }
            let resolvedParent = currentDir.resolvingSymlinksInPath().path
            let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
            guard resolvedParent == canonicalRoot.path || resolvedParent.hasPrefix(rootPrefix) else {
                throw NSError(domain: "DroidBridgeWiFi", code: 400, userInfo: [NSLocalizedDescriptionKey: "Destination path escapes authorized directory."])
            }
        }

        let desiredFilename = relativePath.last!
        let existing = Set((try? fileManager.contentsOfDirectory(atPath: currentDir.path)) ?? [])
        let finalName: String
        if existing.contains(where: { $0.caseInsensitiveCompare(desiredFilename) == .orderedSame }) {
            switch duplicateStrategy {
            case .failOnCollision:
                throw NSError(domain: "DroidBridgeWiFi", code: 409, userInfo: nil)
            case .keepBoth:
                finalName = Self.resolveUniqueFilename(desired: desiredFilename, existingLower: Set(existing.map { $0.lowercased() }))
            }
        } else {
            finalName = desiredFilename
        }

        let targetURL = currentDir.appendingPathComponent(finalName, isDirectory: false)
        guard !fileManager.fileExists(atPath: targetURL.path) else {
            throw NSError(domain: "DroidBridgeWiFi", code: 409, userInfo: nil)
        }
        try fileManager.moveItem(at: stagingURL, to: targetURL)
        return targetURL
    }

    static func resolveUniqueFilename(desired: String, existingLower: Set<String>) -> String {
        if !existingLower.contains(desired.lowercased()) {
            return desired
        }
        let stem: String
        let ext: String
        if let dotIdx = desired.lastIndex(of: "."), dotIdx > desired.startIndex {
            let candidateExt = String(desired[dotIdx...])
            if candidateExt.count > 1 {
                stem = String(desired[..<dotIdx])
                ext = candidateExt
            } else {
                stem = desired
                ext = ""
            }
        } else {
            stem = desired
            ext = ""
        }

        let (baseStem, startNum) = parseTrailingNumberSuffix(stem)
        var counter = startNum
        while true {
            let candidate = "\(baseStem) (\(counter))\(ext)"
            if !existingLower.contains(candidate.lowercased()) {
                return candidate
            }
            counter += 1
        }
    }

    private static func parseTrailingNumberSuffix(_ stem: String) -> (String, Int) {
        guard stem.hasSuffix(")"),
              let openIdx = stem.lastIndex(of: "("),
              openIdx > stem.startIndex,
              stem[stem.index(before: openIdx)] == " " else {
            return (stem, 1)
        }
        let numStart = stem.index(after: openIdx)
        let numEnd = stem.index(before: stem.endIndex)
        let numStr = String(stem[numStart..<numEnd])
        guard let existingNum = Int(numStr), existingNum >= 1 else {
            return (stem, 1)
        }
        return (String(stem[..<stem.index(before: openIdx)]), existingNum + 1)
    }

    private func pruneExpiredLocked(now: Date) {
        var expiredRecords: [BatchRecord] = []
        for (key, var rec) in batches {
            if (rec.state == .pending || rec.state == .accepted),
               rec.activeStreamFileId == nil,
               now.timeIntervalSince(rec.lastActivityAt) >= WiFiProtocol.idleBatchTimeoutSeconds {
                rec.state = .expired
                rec.lastErrorMessage = "Transfer timed out after 10 minutes of inactivity."
                batches[key] = rec
                expiredRecords.append(rec)
                try? fileManager.removeItem(at: stagingRootURL.appendingPathComponent(key, isDirectory: true))
            }
        }
        for rec in expiredRecords {
            emitProgress(for: rec)
        }
    }

    private func activeCountForPairLocked(_ pairId: UUID) -> Int {
        batches.values.filter { $0.pairId == pairId && $0.state.isActiveForConcurrencyLimit }.count
    }

    private func activeCountTotalLocked() -> Int {
        batches.values.filter { $0.state.isActiveForConcurrencyLimit }.count
    }

    private func cleanOrphanedStaging() {
        try? fileManager.removeItem(at: stagingRootURL)
    }

    private func emitProgress(for rec: BatchRecord) {
        let totalBytes = rec.manifest.files.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let completedOrPublished = rec.publishedBytes + (rec.activeStreamFileId != nil ? rec.inFlightBytes : 0)
        let activeName: String
        if let fid = rec.inFlightFileId ?? rec.manifest.files.first(where: { !rec.verifiedFileIds.contains($0.fileId.lowercased()) })?.fileId,
           let mf = rec.manifest.files.first(where: { $0.fileId.caseInsensitiveCompare(fid) == .orderedSame }) {
            activeName = mf.path.last ?? rec.manifest.transferId
        } else {
            activeName = rec.manifest.files.first?.path.last ?? "Wireless Transfer"
        }

        let snapshot = WiFiTransferProgressSnapshot(
            transferId: UUID(uuidString: rec.manifest.transferId) ?? UUID(),
            pairId: rec.pairId,
            direction: rec.manifest.direction,
            state: rec.state,
            currentFileName: activeName,
            completedFileCount: rec.verifiedFileIds.count,
            totalFileCount: rec.manifest.files.count,
            bytesTransferred: min(totalBytes, completedOrPublished),
            totalBytes: totalBytes,
            verifiedFileIds: rec.verifiedFileIds.sorted(),
            lastPublishedFileURL: rec.lastPublishedURL,
            publishedFilesCount: rec.publishedFilesCount,
            errorMessage: rec.lastErrorMessage
        )
        onTransferProgress?(snapshot)
    }

    private func encodeJSONOutcome<T: Encodable>(status: Int, _ value: T) -> WiFiTransferHTTPOutcome {
        let data = (try? JSONEncoder().encode(value)) ?? Data("{\"v\":1}".utf8)
        return .json(status: status, body: data)
    }
}

public struct WiFiTransferHTTPOutcomeError: Error, Sendable {
    public let status: Int
    public let code: WiFiErrorCode
    public let message: String

    public init(status: Int, code: WiFiErrorCode, message: String) {
        self.status = status
        self.code = code
        self.message = message
    }
}
