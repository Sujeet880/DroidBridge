import AppKit
import DroidBridgeTransfer
import Foundation

public enum TransferItemStatus: Equatable, Sendable {
    case pending
    case waitingForConflictResolution
    case transferring
    case cancelling
    case completed
    case failed(message: String, canRetrySafely: Bool)
    case cancelled

    public var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled:
            return true
        case .pending, .waitingForConflictResolution, .transferring, .cancelling:
            return false
        }
    }

    public var isActive: Bool {
        self == .waitingForConflictResolution || self == .transferring || self == .cancelling
    }
}

public enum TransferHistoryOutcome: Codable, Equatable, Sendable {
    case completed
    case skipped
    case failed(String)
    case cancelled
}

public struct TransferHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let fileName: String
    public let isDirectory: Bool
    public let directionLabel: String
    public let deviceName: String
    public let byteCount: UInt64
    public let timestamp: Date
    public let outcome: TransferHistoryOutcome
    public let localDestinationPath: String?
    public let canRetrySafely: Bool

    public init(
        id: UUID = UUID(),
        fileName: String,
        isDirectory: Bool,
        directionLabel: String,
        deviceName: String,
        byteCount: UInt64,
        timestamp: Date = Date(),
        outcome: TransferHistoryOutcome,
        localDestinationPath: String? = nil,
        canRetrySafely: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.isDirectory = isDirectory
        self.directionLabel = directionLabel
        self.deviceName = deviceName
        self.byteCount = byteCount
        self.timestamp = timestamp
        self.outcome = outcome
        self.localDestinationPath = localDestinationPath
        self.canRetrySafely = canRetrySafely
    }
}

public enum TransferRetryRecipe: Sendable {
    case upload(localURL: URL, storageID: StorageID, parentID: RemoteItemID?, destinationLabel: String, deviceID: DeviceID)
    case download(remoteItem: RemoteItem, localDestinationDir: URL, deviceID: DeviceID)
}

public struct TransferQueueItem: Identifiable, Sendable {
    public let id: UUID
    public let batchID: UUID
    public let displayName: String
    public let isDirectory: Bool
    public let direction: TransferDirection
    public let destinationLabel: String
    public let deviceName: String
    public var bytesTotal: UInt64
    public var bytesTransferred: UInt64
    public var status: TransferItemStatus
    public var mebibytesPerSecond: Double
    public var estimatedSecondsRemaining: TimeInterval?
    public var startedAt: Date?
    public let recipe: TransferRetryRecipe
    public let cancellationToken: TransferCancellationToken = TransferCancellationToken()

    public var fractionCompleted: Double {
        guard bytesTotal > 0 else {
            return status == .completed ? 1.0 : 0.0
        }
        return min(1.0, max(0.0, Double(bytesTransferred) / Double(bytesTotal)))
    }
}

public struct BatchTransferSummary: Equatable, Sendable {
    public let totalItemCount: Int
    public let completedCount: Int
    public let queuedCount: Int
    public let activeItemName: String
    public let activeDirection: TransferDirection
    public let totalBytes: UInt64
    public let transferredBytes: UInt64
    public let fractionCompleted: Double
    public let mebibytesPerSecond: Double
    public let estimatedSecondsRemaining: TimeInterval?
    public let isCancelling: Bool
}

public final class TransferHistoryStore: @unchecked Sendable {
    public let fileURL: URL
    public let maxEntries: Int
    private let lock = NSLock()
    private let fileManager: FileManager

    public init(
        fileURL: URL = TransferHistoryStore.defaultFileURL(),
        maxEntries: Int = 100,
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.maxEntries = max(10, maxEntries)
        self.fileManager = fileManager
    }

    public static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("DroidBridge/transfer_history.json")
    }

    public func load() -> [TransferHistoryEntry] {
        lock.withLock {
            guard let data = try? Data(contentsOf: fileURL) else { return [] }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = (try? decoder.decode([TransferHistoryEntry].self, from: data)) ?? []
            return Array(decoded.prefix(maxEntries))
        }
    }

    public func save(_ entries: [TransferHistoryEntry]) {
        let bounded = Array(entries.prefix(maxEntries))
        lock.withLock {
            let parent = fileURL.deletingLastPathComponent()
            try? fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(bounded) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }
}

@MainActor
public final class TransferQueueCoordinator: ObservableObject {
    @Published public private(set) var pendingItems: [TransferQueueItem] = []
    @Published public private(set) var activeItem: TransferQueueItem?
    @Published public private(set) var history: [TransferHistoryEntry] = []

    public let historyStore: TransferHistoryStore

    private var retryRecipesByHistoryID: [UUID: TransferRetryRecipe] = [:]
    private var activeCancellationToken: TransferCancellationToken?
    private var runnerTask: Task<Void, Never>?
    private var batchRemainingCount: [UUID: Int] = [:]
    private var batchHadFailure: Set<UUID> = []
    private var batchConflictDecisions: [UUID: TransferConflictAction] = [:]
    private var batchContinuations: [UUID: [CheckedContinuation<Bool, Never>]] = [:]
    private var runTotalItems: Int = 0
    private var runCompletedItems: Int = 0
    private var runCompletedBytes: UInt64 = 0
    private var runSkippedItems: Int = 0

    public var isTransferringOrQueued: Bool {
        activeItem != nil || !pendingItems.isEmpty
    }

    public var isCancellingActive: Bool {
        activeItem?.status == .cancelling
    }

    public var batchSummary: BatchTransferSummary? {
        guard let active = activeItem else { return nil }
        let pendingBytes = pendingItems.reduce(0 as UInt64) { $0 + $1.bytesTotal }
        let totalBytes = runCompletedBytes + active.bytesTotal + pendingBytes
        let transferredBytes = runCompletedBytes + active.bytesTransferred
        let fraction = totalBytes > 0
            ? min(1.0, max(0.0, Double(transferredBytes) / Double(totalBytes)))
            : active.fractionCompleted

        let remainingBytes = totalBytes > transferredBytes ? (totalBytes - transferredBytes) : 0
        let speedBytesPerSec = active.mebibytesPerSecond * 1024.0 * 1024.0
        let eta: TimeInterval?
        if speedBytesPerSec > 4096, remainingBytes > 0,
           let started = active.startedAt, Date().timeIntervalSince(started) >= 0.8 {
            eta = Double(remainingBytes) / speedBytesPerSec
        } else {
            eta = active.estimatedSecondsRemaining
        }

        return BatchTransferSummary(
            totalItemCount: max(runTotalItems, runCompletedItems + 1 + pendingItems.count),
            completedCount: runCompletedItems,
            queuedCount: pendingItems.count,
            activeItemName: active.displayName,
            activeDirection: active.direction,
            totalBytes: totalBytes,
            transferredBytes: transferredBytes,
            fractionCompleted: fraction,
            mebibytesPerSecond: active.mebibytesPerSecond,
            estimatedSecondsRemaining: eta,
            isCancelling: active.status == .cancelling
        )
    }

    public init(historyStore: TransferHistoryStore = TransferHistoryStore()) {
        self.historyStore = historyStore
        self.history = historyStore.load()
    }

    @discardableResult
    public func enqueueUploads(
        urls: [URL],
        storageID: StorageID,
        parentID: RemoteItemID?,
        destinationLabel: String,
        deviceID: DeviceID,
        deviceName: String,
        sessionProvider: @escaping @MainActor () -> (any DeviceSession)?,
        onItemProgress: @escaping @MainActor (TransferProgress, String, TransferDirection, String) -> Void,
        onItemCompleted: @escaping @MainActor (TransferDirection) async -> Void,
        onTransferFailure: @escaping @MainActor (Error, String, TransferDirection, String) async -> Void,
        onQueueIdle: @escaping @MainActor (String?) async -> Void,
        onResolveConflict: (@MainActor (TransferConflictInfo) async -> TransferConflictResolution)? = nil
    ) async -> Bool {
        let batchID = UUID()
        var created: [TransferQueueItem] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isDir = values?.isDirectory == true
            let size = isDir ? 0 : UInt64(max(0, values?.fileSize ?? 0))
            created.append(
                TransferQueueItem(
                    id: UUID(),
                    batchID: batchID,
                    displayName: url.lastPathComponent,
                    isDirectory: isDir,
                    direction: .macToAndroid,
                    destinationLabel: destinationLabel,
                    deviceName: deviceName,
                    bytesTotal: size,
                    bytesTransferred: 0,
                    status: .pending,
                    mebibytesPerSecond: 0,
                    estimatedSecondsRemaining: nil,
                    startedAt: nil,
                    recipe: .upload(
                        localURL: url,
                        storageID: storageID,
                        parentID: parentID,
                        destinationLabel: destinationLabel,
                        deviceID: deviceID
                    )
                )
            )
        }
        guard !created.isEmpty else { return false }
        return await enqueueBatchAndWait(
            batchID: batchID,
            items: created,
            sessionProvider: sessionProvider,
            onItemProgress: onItemProgress,
            onItemCompleted: onItemCompleted,
            onTransferFailure: onTransferFailure,
            onQueueIdle: onQueueIdle,
            onResolveConflict: onResolveConflict
        )
    }

    @discardableResult
    public func enqueueDownloads(
        items: [RemoteItem],
        localDestinationDir: URL,
        deviceID: DeviceID,
        deviceName: String,
        sessionProvider: @escaping @MainActor () -> (any DeviceSession)?,
        onItemProgress: @escaping @MainActor (TransferProgress, String, TransferDirection, String) -> Void,
        onItemCompleted: @escaping @MainActor (TransferDirection) async -> Void,
        onTransferFailure: @escaping @MainActor (Error, String, TransferDirection, String) async -> Void,
        onQueueIdle: @escaping @MainActor (String?) async -> Void,
        onResolveConflict: (@MainActor (TransferConflictInfo) async -> TransferConflictResolution)? = nil
    ) async -> Bool {
        let batchID = UUID()
        let created = items.map { item in
            TransferQueueItem(
                id: UUID(),
                batchID: batchID,
                displayName: item.name,
                isDirectory: item.isDirectory,
                direction: .androidToMac,
                destinationLabel: localDestinationDir.lastPathComponent,
                deviceName: deviceName,
                bytesTotal: item.size,
                bytesTransferred: 0,
                status: .pending,
                mebibytesPerSecond: 0,
                estimatedSecondsRemaining: nil,
                startedAt: nil,
                recipe: .download(
                    remoteItem: item,
                    localDestinationDir: localDestinationDir,
                    deviceID: deviceID
                )
            )
        }
        guard !created.isEmpty else { return false }
        return await enqueueBatchAndWait(
            batchID: batchID,
            items: created,
            sessionProvider: sessionProvider,
            onItemProgress: onItemProgress,
            onItemCompleted: onItemCompleted,
            onTransferFailure: onTransferFailure,
            onQueueIdle: onQueueIdle,
            onResolveConflict: onResolveConflict
        )
    }

    public func canRetry(historyEntryID: UUID, activeDeviceID: DeviceID?, isSessionReady: Bool) -> Bool {
        guard isSessionReady,
              let activeDeviceID,
              let recipe = retryRecipesByHistoryID[historyEntryID],
              let entry = history.first(where: { $0.id == historyEntryID }),
              entry.canRetrySafely else {
            return false
        }
        switch recipe {
        case .upload(let url, _, _, _, let devID):
            return devID == activeDeviceID && FileManager.default.fileExists(atPath: url.path)
        case .download(let item, let dir, let devID):
            var isDir: ObjCBool = false
            return devID == activeDeviceID &&
                FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) &&
                isDir.boolValue &&
                !item.name.isEmpty
        }
    }

    @discardableResult
    public func retry(
        historyEntryID: UUID,
        activeDeviceID: DeviceID?,
        deviceName: String,
        isSessionReady: Bool,
        sessionProvider: @escaping @MainActor () -> (any DeviceSession)?,
        onItemProgress: @escaping @MainActor (TransferProgress, String, TransferDirection, String) -> Void,
        onItemCompleted: @escaping @MainActor (TransferDirection) async -> Void,
        onTransferFailure: @escaping @MainActor (Error, String, TransferDirection, String) async -> Void,
        onQueueIdle: @escaping @MainActor (String?) async -> Void,
        onResolveConflict: (@MainActor (TransferConflictInfo) async -> TransferConflictResolution)? = nil
    ) async -> Bool {
        guard canRetry(historyEntryID: historyEntryID, activeDeviceID: activeDeviceID, isSessionReady: isSessionReady),
              let recipe = retryRecipesByHistoryID[historyEntryID],
              let entry = history.first(where: { $0.id == historyEntryID }) else {
            return false
        }

        retryRecipesByHistoryID.removeValue(forKey: historyEntryID)
        let batchID = UUID()
        let qItem: TransferQueueItem
        switch recipe {
        case .upload(let url, let storageID, let parentID, let destLabel, let devID):
            qItem = TransferQueueItem(
                id: UUID(),
                batchID: batchID,
                displayName: url.lastPathComponent,
                isDirectory: entry.isDirectory,
                direction: .macToAndroid,
                destinationLabel: destLabel,
                deviceName: deviceName,
                bytesTotal: entry.byteCount,
                bytesTransferred: 0,
                status: .pending,
                mebibytesPerSecond: 0,
                estimatedSecondsRemaining: nil,
                startedAt: nil,
                recipe: .upload(localURL: url, storageID: storageID, parentID: parentID, destinationLabel: destLabel, deviceID: devID)
            )
        case .download(let remoteItem, let localDir, let devID):
            qItem = TransferQueueItem(
                id: UUID(),
                batchID: batchID,
                displayName: remoteItem.name,
                isDirectory: remoteItem.isDirectory,
                direction: .androidToMac,
                destinationLabel: localDir.lastPathComponent,
                deviceName: deviceName,
                bytesTotal: remoteItem.size,
                bytesTransferred: 0,
                status: .pending,
                mebibytesPerSecond: 0,
                estimatedSecondsRemaining: nil,
                startedAt: nil,
                recipe: .download(remoteItem: remoteItem, localDestinationDir: localDir, deviceID: devID)
            )
        }

        return await enqueueBatchAndWait(
            batchID: batchID,
            items: [qItem],
            sessionProvider: sessionProvider,
            onItemProgress: onItemProgress,
            onItemCompleted: onItemCompleted,
            onTransferFailure: onTransferFailure,
            onQueueIdle: onQueueIdle,
            onResolveConflict: onResolveConflict
        )
    }

    public func cancelPendingItem(id: UUID) {
        guard let idx = pendingItems.firstIndex(where: { $0.id == id }) else { return }
        let removed = pendingItems.remove(at: idx)
        recordHistory(
            TransferHistoryEntry(
                fileName: removed.displayName,
                isDirectory: removed.isDirectory,
                directionLabel: removed.direction.rawValue,
                deviceName: removed.deviceName,
                byteCount: removed.bytesTotal,
                outcome: .cancelled,
                canRetrySafely: false
            ),
            recipe: nil
        )
        markBatchItemFinished(batchID: removed.batchID, succeeded: false)
    }

    public func cancelActive() {
        if var current = activeItem {
            if current.status == .transferring {
                current.status = .cancelling
                activeItem = current
                current.cancellationToken.cancel()
                activeCancellationToken?.cancel()
                return
            } else if current.status == .waitingForConflictResolution {
                current.cancellationToken.cancel()
                activeCancellationToken?.cancel()
                return
            }
        }
        if let firstPending = pendingItems.first {
            firstPending.cancellationToken.cancel()
        }
    }

    public func cancelAll() {
        let cancelledPending = pendingItems
        pendingItems.removeAll()
        for item in cancelledPending {
            recordHistory(
                TransferHistoryEntry(
                    fileName: item.displayName,
                    isDirectory: item.isDirectory,
                    directionLabel: item.direction.rawValue,
                    deviceName: item.deviceName,
                    byteCount: item.bytesTotal,
                    outcome: .cancelled,
                    canRetrySafely: false
                ),
                recipe: nil
            )
            markBatchItemFinished(batchID: item.batchID, succeeded: false)
        }
        cancelActive()
    }

    public func recordExternalTransferHistory(_ entry: TransferHistoryEntry) {
        recordHistory(entry, recipe: nil)
    }

    public func removeHistoryEntry(id: UUID) {
        history.removeAll { $0.id == id }
        retryRecipesByHistoryID.removeValue(forKey: id)
        historyStore.save(history)
    }

    public func clearHistory() {
        history.removeAll()
        retryRecipesByHistoryID.removeAll()
        historyStore.save(history)
    }

    public func canRevealInFinder(entry: TransferHistoryEntry) -> Bool {
        guard let path = entry.localDestinationPath else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    public func revealInFinder(entry: TransferHistoryEntry) {
        guard let path = entry.localDestinationPath,
              FileManager.default.fileExists(atPath: path) else {
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    public func invalidateRetriesOnDisconnect() {
        retryRecipesByHistoryID.removeAll()
        history = history.map { entry in
            guard entry.canRetrySafely else { return entry }
            return TransferHistoryEntry(
                id: entry.id,
                fileName: entry.fileName,
                isDirectory: entry.isDirectory,
                directionLabel: entry.directionLabel,
                deviceName: entry.deviceName,
                byteCount: entry.byteCount,
                timestamp: entry.timestamp,
                outcome: entry.outcome,
                localDestinationPath: entry.localDestinationPath,
                canRetrySafely: false
            )
        }
        historyStore.save(history)
    }

    // MARK: - Sequential Runner

    private func enqueueBatchAndWait(
        batchID: UUID,
        items: [TransferQueueItem],
        sessionProvider: @escaping @MainActor () -> (any DeviceSession)?,
        onItemProgress: @escaping @MainActor (TransferProgress, String, TransferDirection, String) -> Void,
        onItemCompleted: @escaping @MainActor (TransferDirection) async -> Void,
        onTransferFailure: @escaping @MainActor (Error, String, TransferDirection, String) async -> Void,
        onQueueIdle: @escaping @MainActor (String?) async -> Void,
        onResolveConflict: (@MainActor (TransferConflictInfo) async -> TransferConflictResolution)? = nil
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            if activeItem == nil && pendingItems.isEmpty {
                runTotalItems = items.count
                runCompletedItems = 0
                runCompletedBytes = 0
                runSkippedItems = 0
            } else {
                runTotalItems += items.count
            }

            batchRemainingCount[batchID] = items.count
            batchContinuations[batchID, default: []].append(continuation)
            pendingItems.append(contentsOf: items)

            if runnerTask == nil {
                runnerTask = Task { [weak self] in
                    guard let self else { return }
                    await self.drainQueue(
                        sessionProvider: sessionProvider,
                        onItemProgress: onItemProgress,
                        onItemCompleted: onItemCompleted,
                        onTransferFailure: onTransferFailure,
                        onQueueIdle: onQueueIdle,
                        onResolveConflict: onResolveConflict
                    )
                    self.runnerTask = nil
                }
            }
        }
    }

    private func markBatchItemFinished(batchID: UUID, succeeded: Bool) {
        if !succeeded {
            batchHadFailure.insert(batchID)
        }
        guard let remaining = batchRemainingCount[batchID] else { return }
        let updated = remaining - 1
        if updated <= 0 {
            batchRemainingCount.removeValue(forKey: batchID)
            batchConflictDecisions.removeValue(forKey: batchID)
            let ok = !batchHadFailure.contains(batchID)
            batchHadFailure.remove(batchID)
            let waiters = batchContinuations.removeValue(forKey: batchID) ?? []
            for cont in waiters {
                cont.resume(returning: ok)
            }
        } else {
            batchRemainingCount[batchID] = updated
        }
    }

    private func resolveConflictAction(
        for conflict: TransferConflictInfo,
        item: inout TransferQueueItem,
        onResolveConflict: (@MainActor (TransferConflictInfo) async -> TransferConflictResolution)?
    ) async -> TransferConflictAction? {
        guard let onResolveConflict else { return nil }
        if let savedAction = batchConflictDecisions[item.batchID] {
            return savedAction
        }
        item.status = .waitingForConflictResolution
        activeItem = item
        let resolution = await onResolveConflict(conflict)
        if resolution.applyToRemainingInBatch && (resolution.action == .keepBoth || resolution.action == .skip) {
            batchConflictDecisions[item.batchID] = resolution.action
        }
        if item.cancellationToken.isCancelled {
            return .cancel
        }
        return resolution.action
    }

    private func drainQueue(
        sessionProvider: @escaping @MainActor () -> (any DeviceSession)?,
        onItemProgress: @escaping @MainActor (TransferProgress, String, TransferDirection, String) -> Void,
        onItemCompleted: @escaping @MainActor (TransferDirection) async -> Void,
        onTransferFailure: @escaping @MainActor (Error, String, TransferDirection, String) async -> Void,
        onQueueIdle: @escaping @MainActor (String?) async -> Void,
        onResolveConflict: (@MainActor (TransferConflictInfo) async -> TransferConflictResolution)? = nil
    ) async {
        var lastSuccessNotice: String?

        while !pendingItems.isEmpty {
            var next = pendingItems.removeFirst()
            guard let session = sessionProvider(), session.state == .connected else {
                let err = TransferError.deviceUnavailable("Phone session disconnected")
                let friendly = UserFacingErrorMapper.message(for: err)
                let canRetry = canRetrySafely(error: err, item: next, bytesTransferred: 0)
                recordHistory(
                    TransferHistoryEntry(
                        fileName: next.displayName,
                        isDirectory: next.isDirectory,
                        directionLabel: next.direction.rawValue,
                        deviceName: next.deviceName,
                        byteCount: next.bytesTotal,
                        outcome: .failed(friendly),
                        canRetrySafely: canRetry
                    ),
                    recipe: canRetry ? next.recipe : nil
                )
                let orphaned = pendingItems
                pendingItems.removeAll()
                for rem in orphaned {
                    recordHistory(
                        TransferHistoryEntry(
                            fileName: rem.displayName,
                            isDirectory: rem.isDirectory,
                            directionLabel: rem.direction.rawValue,
                            deviceName: rem.deviceName,
                            byteCount: rem.bytesTotal,
                            outcome: .failed(friendly),
                            canRetrySafely: false
                        ),
                        recipe: nil
                    )
                }
                await onTransferFailure(err, next.displayName, next.direction, next.deviceName)
                await onQueueIdle(nil)
                markBatchItemFinished(batchID: next.batchID, succeeded: false)
                for rem in orphaned {
                    markBatchItemFinished(batchID: rem.batchID, succeeded: false)
                }
                return
            }

            let token = next.cancellationToken
            activeCancellationToken = token
            if token.isCancelled {
                recordHistory(
                    TransferHistoryEntry(
                        fileName: next.displayName,
                        isDirectory: next.isDirectory,
                        directionLabel: next.direction.rawValue,
                        deviceName: next.deviceName,
                        byteCount: next.bytesTotal,
                        outcome: .cancelled,
                        canRetrySafely: false
                    ),
                    recipe: nil
                )
                let preCancelErr = TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
                await onTransferFailure(preCancelErr, next.displayName, next.direction, next.deviceName)
                markBatchItemFinished(batchID: next.batchID, succeeded: false)
                continue
            }

            let itemID = next.id
            let peerName = next.deviceName
            let labelName = runTotalItems > 1
                ? "\(next.displayName) (\(runCompletedItems + 1)/\(runTotalItems))"
                : next.displayName

            do {
                let savedLocalURL: URL?
                let transferredBytes: UInt64
                var recordedName = next.displayName

                switch next.recipe {
                case .upload(let url, let storageID, let parentID, let destLabel, _):
                    var targetRemoteName = url.lastPathComponent
                    if onResolveConflict != nil {
                        let existing = try await session.listItems(in: storageID, parent: parentID)
                        if let collision = existing.first(where: { CollisionResolver.namesEqual($0.name, targetRemoteName) }) {
                            let localAttrs = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                            let itemIsDir = next.isDirectory || collision.isDirectory
                            let proposedName = CollisionResolver.uniqueName(
                                baseName: targetRemoteName,
                                existingNames: Set(existing.map(\.name)),
                                isDirectory: itemIsDir
                            )
                            let remainingInTransfer = pendingItems.filter { $0.batchID == next.batchID }.count
                            let conflict = TransferConflictInfo(
                                existingName: collision.name,
                                incomingName: targetRemoteName,
                                proposedKeepBothName: proposedName,
                                isDirectory: itemIsDir,
                                directionLabel: TransferDirection.macToAndroid.rawValue,
                                destinationFolderName: destLabel,
                                existingSize: collision.isDirectory ? nil : collision.size,
                                incomingSize: next.isDirectory ? nil : UInt64(max(0, localAttrs?.fileSize ?? Int(clamping: next.bytesTotal))),
                                existingModifiedAt: collision.modifiedAt,
                                incomingModifiedAt: localAttrs?.contentModificationDate,
                                remainingQueuedCount: remainingInTransfer
                            )
                            let action = await resolveConflictAction(for: conflict, item: &next, onResolveConflict: onResolveConflict)
                            if action == .skip {
                                activeCancellationToken = nil
                                activeItem = nil
                                runSkippedItems += 1
                                recordHistory(
                                    TransferHistoryEntry(
                                        fileName: next.displayName,
                                        isDirectory: next.isDirectory,
                                        directionLabel: next.direction.rawValue,
                                        deviceName: next.deviceName,
                                        byteCount: next.bytesTotal,
                                        outcome: .skipped,
                                        canRetrySafely: false
                                    ),
                                    recipe: nil
                                )
                                lastSuccessNotice = runCompletedItems == 0
                                    ? "Skipped \(runSkippedItems) existing item(s)"
                                    : "Saved \(runCompletedItems) item(s), skipped \(runSkippedItems)"
                                markBatchItemFinished(batchID: next.batchID, succeeded: true)
                                continue
                            } else if action == .cancel {
                                throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
                            } else if action == .keepBoth {
                                let freshExisting = try await session.listItems(in: storageID, parent: parentID)
                                targetRemoteName = CollisionResolver.uniqueName(
                                    baseName: targetRemoteName,
                                    existingNames: Set(freshExisting.map(\.name)),
                                    isDirectory: next.isDirectory
                                )
                            }
                        }
                    }
                    recordedName = targetRemoteName

                    next.status = .transferring
                    next.startedAt = Date()
                    activeItem = next

                    if next.isDirectory {
                        let result = try await session.uploadDirectory(
                            from: url,
                            toStorage: storageID,
                            parent: parentID,
                            remoteFolderName: targetRemoteName,
                            collisionPolicy: .fail,
                            cancellation: token
                        ) { [weak self] progress in
                            Task { @MainActor [weak self] in
                                self?.updateActiveProgress(id: itemID, progress: progress)
                                onItemProgress(progress, labelName, .macToAndroid, peerName)
                            }
                        }
                        transferredBytes = result.summary.bytesTransferred
                    } else {
                        let uploaded = try await session.uploadFile(
                            from: url,
                            toStorage: storageID,
                            parent: parentID,
                            remoteName: targetRemoteName,
                            collisionPolicy: .fail,
                            cancellation: token
                        ) { [weak self] progress in
                            Task { @MainActor [weak self] in
                                self?.updateActiveProgress(id: itemID, progress: progress)
                                onItemProgress(progress, labelName, .macToAndroid, peerName)
                            }
                        }
                        transferredBytes = uploaded.size
                    }
                    savedLocalURL = nil
                    lastSuccessNotice = runTotalItems == 1
                        ? "Sent \(recordedName) to \(destLabel)"
                        : "Sent \(runCompletedItems + 1) items to \(destLabel)"

                case .download(let remoteItem, let destinationDir, _):
                    var targetLocalName = remoteItem.name
                    if onResolveConflict != nil {
                        let fm = FileManager.default
                        let existingNames = (try? fm.contentsOfDirectory(atPath: destinationDir.path)) ?? []
                        if let matchedExisting = existingNames.first(where: { CollisionResolver.namesEqual($0, targetLocalName) }) {
                            let existingURL = destinationDir.appendingPathComponent(matchedExisting)
                            let existingAttrs = try? existingURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
                            let existingIsDir = existingAttrs?.isDirectory == true
                            let itemIsDir = remoteItem.isDirectory || existingIsDir
                            let proposedName = CollisionResolver.uniqueName(
                                baseName: targetLocalName,
                                existingNames: Set(existingNames),
                                isDirectory: itemIsDir
                            )
                            let remainingInTransfer = pendingItems.filter { $0.batchID == next.batchID }.count
                            let conflict = TransferConflictInfo(
                                existingName: matchedExisting,
                                incomingName: targetLocalName,
                                proposedKeepBothName: proposedName,
                                isDirectory: itemIsDir,
                                directionLabel: TransferDirection.androidToMac.rawValue,
                                destinationFolderName: destinationDir.lastPathComponent,
                                existingSize: existingIsDir ? nil : UInt64(max(0, existingAttrs?.fileSize ?? 0)),
                                incomingSize: remoteItem.isDirectory ? nil : remoteItem.size,
                                existingModifiedAt: existingAttrs?.contentModificationDate,
                                incomingModifiedAt: remoteItem.modifiedAt,
                                remainingQueuedCount: remainingInTransfer
                            )
                            let action = await resolveConflictAction(for: conflict, item: &next, onResolveConflict: onResolveConflict)
                            if action == .skip {
                                activeCancellationToken = nil
                                activeItem = nil
                                runSkippedItems += 1
                                recordHistory(
                                    TransferHistoryEntry(
                                        fileName: next.displayName,
                                        isDirectory: next.isDirectory,
                                        directionLabel: next.direction.rawValue,
                                        deviceName: next.deviceName,
                                        byteCount: next.bytesTotal,
                                        outcome: .skipped,
                                        canRetrySafely: false
                                    ),
                                    recipe: nil
                                )
                                lastSuccessNotice = runCompletedItems == 0
                                    ? "Skipped \(runSkippedItems) existing item(s)"
                                    : "Saved \(runCompletedItems) item(s), skipped \(runSkippedItems)"
                                markBatchItemFinished(batchID: next.batchID, succeeded: true)
                                continue
                            } else if action == .cancel {
                                throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
                            } else if action == .keepBoth {
                                let freshNames = (try? fm.contentsOfDirectory(atPath: destinationDir.path)) ?? []
                                targetLocalName = CollisionResolver.uniqueName(
                                    baseName: targetLocalName,
                                    existingNames: Set(freshNames),
                                    isDirectory: remoteItem.isDirectory
                                )
                            }
                        }
                    }
                    recordedName = targetLocalName

                    next.status = .transferring
                    next.startedAt = Date()
                    activeItem = next

                    if remoteItem.isDirectory {
                        let result = try await session.downloadDirectory(
                            itemID: remoteItem.id,
                            to: destinationDir,
                            localFolderName: targetLocalName,
                            collisionPolicy: .fail,
                            cancellation: token
                        ) { [weak self] progress in
                            Task { @MainActor [weak self] in
                                self?.updateActiveProgress(id: itemID, progress: progress)
                                onItemProgress(progress, labelName, .androidToMac, peerName)
                            }
                        }
                        savedLocalURL = result.localRoot
                        transferredBytes = result.summary.bytesTransferred
                    } else {
                        let targetURL = destinationDir.appendingPathComponent(targetLocalName)
                        let resultURL = try await session.downloadFile(
                            itemID: remoteItem.id,
                            to: targetURL,
                            collisionPolicy: .fail,
                            cancellation: token
                        ) { [weak self] progress in
                            Task { @MainActor [weak self] in
                                self?.updateActiveProgress(id: itemID, progress: progress)
                                onItemProgress(progress, labelName, .androidToMac, peerName)
                            }
                        }
                        savedLocalURL = resultURL
                        transferredBytes = max(next.bytesTotal, activeItem?.bytesTransferred ?? next.bytesTotal)
                    }
                    lastSuccessNotice = runTotalItems == 1
                        ? "Saved \(recordedName) to \(destinationDir.lastPathComponent)"
                        : "Saved \(runCompletedItems + 1) items to \(destinationDir.lastPathComponent)"
                }

                activeCancellationToken = nil
                runCompletedItems += 1
                runCompletedBytes += max(next.bytesTotal, transferredBytes)
                activeItem = nil

                recordHistory(
                    TransferHistoryEntry(
                        fileName: recordedName,
                        isDirectory: next.isDirectory,
                        directionLabel: next.direction.rawValue,
                        deviceName: next.deviceName,
                        byteCount: max(next.bytesTotal, transferredBytes),
                        outcome: .completed,
                        localDestinationPath: savedLocalURL?.path,
                        canRetrySafely: false
                    ),
                    recipe: nil
                )
                await onItemCompleted(next.direction)
                markBatchItemFinished(batchID: next.batchID, succeeded: true)
            } catch {
                activeCancellationToken = nil
                let bytesBeforeFail = activeItem?.bytesTransferred ?? 0
                activeItem = nil

                let isCancelled: Bool
                if let tErr = error as? TransferError, case .cancelled = tErr {
                    isCancelled = true
                } else {
                    isCancelled = false
                }

                if isCancelled {
                    recordHistory(
                        TransferHistoryEntry(
                            fileName: next.displayName,
                            isDirectory: next.isDirectory,
                            directionLabel: next.direction.rawValue,
                            deviceName: next.deviceName,
                            byteCount: next.bytesTotal,
                            outcome: .cancelled,
                            canRetrySafely: false
                        ),
                        recipe: nil
                    )

                    let cancelledRemaining = pendingItems
                    pendingItems.removeAll()
                    for rem in cancelledRemaining {
                        recordHistory(
                            TransferHistoryEntry(
                                fileName: rem.displayName,
                                isDirectory: rem.isDirectory,
                                directionLabel: rem.direction.rawValue,
                                deviceName: rem.deviceName,
                                byteCount: rem.bytesTotal,
                                outcome: .cancelled,
                                canRetrySafely: false
                            ),
                            recipe: nil
                        )
                    }
                    await onTransferFailure(error, labelName, next.direction, next.deviceName)
                    await onQueueIdle(nil)
                    markBatchItemFinished(batchID: next.batchID, succeeded: false)
                    for rem in cancelledRemaining {
                        markBatchItemFinished(batchID: rem.batchID, succeeded: false)
                    }
                    return
                }

                let friendly = UserFacingErrorMapper.message(for: error)
                let canRetry = canRetrySafely(error: error, item: next, bytesTransferred: bytesBeforeFail)
                recordHistory(
                    TransferHistoryEntry(
                        fileName: next.displayName,
                        isDirectory: next.isDirectory,
                        directionLabel: next.direction.rawValue,
                        deviceName: next.deviceName,
                        byteCount: next.bytesTotal,
                        outcome: .failed(friendly),
                        canRetrySafely: canRetry
                    ),
                    recipe: canRetry ? next.recipe : nil
                )

                if let tErr = error as? TransferError, isSessionBreakError(tErr) {
                    let failedRemaining = pendingItems
                    pendingItems.removeAll()
                    for rem in failedRemaining {
                        recordHistory(
                            TransferHistoryEntry(
                                fileName: rem.displayName,
                                isDirectory: rem.isDirectory,
                                directionLabel: rem.direction.rawValue,
                                deviceName: rem.deviceName,
                                byteCount: rem.bytesTotal,
                                outcome: .failed(friendly),
                                canRetrySafely: false
                            ),
                            recipe: nil
                        )
                    }
                    await onTransferFailure(error, labelName, next.direction, next.deviceName)
                    await onQueueIdle(nil)
                    markBatchItemFinished(batchID: next.batchID, succeeded: false)
                    for rem in failedRemaining {
                        markBatchItemFinished(batchID: rem.batchID, succeeded: false)
                    }
                    return
                }

                await onTransferFailure(error, labelName, next.direction, next.deviceName)
                markBatchItemFinished(batchID: next.batchID, succeeded: false)
            }
        }

        await onQueueIdle(lastSuccessNotice)
    }

    private func isSessionBreakError(_ err: TransferError) -> Bool {
        switch err {
        case .deviceDisconnected, .deviceUnavailable, .sessionRecoveryRequired, .sessionClosed:
            return true
        default:
            return false
        }
    }

    private func canRetrySafely(error: Error, item: TransferQueueItem, bytesTransferred: UInt64) -> Bool {
        if item.direction == .macToAndroid {
            // Never retry ambiguous partial uploads!
            if bytesTransferred > 0 { return false }
            if let tErr = error as? TransferError {
                switch tErr {
                case .destinationAlreadyExists:
                    return true
                default:
                    return false
                }
            }
            return false
        } else {
            if let tErr = error as? TransferError {
                switch tErr {
                case .cancelled, .sessionRecoveryRequired, .deviceDisconnected, .deviceUnavailable, .sessionClosed:
                    return false
                case .destinationAlreadyExists, .ioFailure:
                    return true
                default:
                    return false
                }
            }
            return true
        }
    }

    private func updateActiveProgress(id: UUID, progress: TransferProgress) {
        guard var current = activeItem, current.id == id else { return }
        if progress.totalBytes > current.bytesTotal {
            current.bytesTotal = progress.totalBytes
        }
        current.bytesTransferred = progress.bytesTransferred
        current.mebibytesPerSecond = progress.mebibytesPerSecond
        if progress.state == .cancelling {
            current.status = .cancelling
        }
        let remaining = current.bytesTotal > current.bytesTransferred ? (current.bytesTotal - current.bytesTransferred) : 0
        let bps = progress.mebibytesPerSecond * 1024.0 * 1024.0
        if bps > 4096, remaining > 0, progress.elapsedSeconds >= 0.8 {
            current.estimatedSecondsRemaining = Double(remaining) / bps
        }
        activeItem = current
    }

    private func recordHistory(_ entry: TransferHistoryEntry, recipe: TransferRetryRecipe?) {
        history.insert(entry, at: 0)
        if let recipe, entry.canRetrySafely {
            retryRecipesByHistoryID[entry.id] = recipe
        }
        if history.count > historyStore.maxEntries {
            let overflow = history.dropFirst(historyStore.maxEntries)
            for removed in overflow {
                retryRecipesByHistoryID.removeValue(forKey: removed.id)
            }
            history = Array(history.prefix(historyStore.maxEntries))
        }
        historyStore.save(history)
    }
}
