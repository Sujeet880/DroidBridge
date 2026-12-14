import Foundation

public struct DeviceID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

public struct StorageID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

public struct RemoteItemID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

public enum TransportKind: String, Sendable, Codable {
    case usbMTP = "usb-mtp"
    case wifi = "wifi"
}

public struct TransferCapabilities: Equatable, Sendable, Codable {
    public let canListStorages: Bool
    public let canListDirectory: Bool
    public let canUploadFile: Bool
    public let canDownloadFile: Bool
    public let canCreateFolder: Bool
    public let canRenameItem: Bool
    public let canDeleteFile: Bool
    public let canDeleteEmptyFolder: Bool
    public let canReportProgress: Bool
    public let canCancelTransfer: Bool
    public let supportsEmptyFiles: Bool
    public let supportsPartialObjectRead: Bool
    public let supportsPartialObjectWrite: Bool
    public let supportsMoveObject: Bool
    public let supportsCopyObject: Bool
    public let canFetchThumbnails: Bool

    public init(
        canListStorages: Bool = true,
        canListDirectory: Bool = true,
        canUploadFile: Bool = true,
        canDownloadFile: Bool = true,
        canCreateFolder: Bool = true,
        canRenameItem: Bool = true,
        canDeleteFile: Bool = true,
        canDeleteEmptyFolder: Bool = true,
        canReportProgress: Bool = true,
        canCancelTransfer: Bool = true,
        supportsEmptyFiles: Bool = true,
        supportsPartialObjectRead: Bool = false,
        supportsPartialObjectWrite: Bool = false,
        supportsMoveObject: Bool = false,
        supportsCopyObject: Bool = false,
        canFetchThumbnails: Bool = false
    ) {
        self.canListStorages = canListStorages
        self.canListDirectory = canListDirectory
        self.canUploadFile = canUploadFile
        self.canDownloadFile = canDownloadFile
        self.canCreateFolder = canCreateFolder
        self.canRenameItem = canRenameItem
        self.canDeleteFile = canDeleteFile
        self.canDeleteEmptyFolder = canDeleteEmptyFolder
        self.canReportProgress = canReportProgress
        self.canCancelTransfer = canCancelTransfer
        self.supportsEmptyFiles = supportsEmptyFiles
        self.supportsPartialObjectRead = supportsPartialObjectRead
        self.supportsPartialObjectWrite = supportsPartialObjectWrite
        self.supportsMoveObject = supportsMoveObject
        self.supportsCopyObject = supportsCopyObject
        self.canFetchThumbnails = canFetchThumbnails
    }
}

public struct DeviceInfo: Equatable, Sendable, Codable {
    public let id: DeviceID
    public let manufacturer: String
    public let model: String
    public let friendlyName: String
    public let deviceVersion: String?
    public let transport: TransportKind
    public let capabilities: TransferCapabilities

    public init(
        id: DeviceID,
        manufacturer: String,
        model: String,
        friendlyName: String,
        deviceVersion: String? = nil,
        transport: TransportKind,
        capabilities: TransferCapabilities = TransferCapabilities()
    ) {
        self.id = id
        self.manufacturer = manufacturer
        self.model = model
        self.friendlyName = friendlyName
        self.deviceVersion = deviceVersion
        self.transport = transport
        self.capabilities = capabilities
    }
}

public struct StorageInfo: Equatable, Sendable, Codable {
    public let id: StorageID
    public let name: String
    public let volumeIdentifier: String?
    public let totalBytes: UInt64
    public let freeBytes: UInt64
    public let isReadOnly: Bool

    public init(
        id: StorageID,
        name: String,
        volumeIdentifier: String? = nil,
        totalBytes: UInt64,
        freeBytes: UInt64,
        isReadOnly: Bool = false
    ) {
        self.id = id
        self.name = name
        self.volumeIdentifier = volumeIdentifier
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.isReadOnly = isReadOnly
    }
}

public enum RemoteMediaKind: String, Equatable, Sendable, Codable {
    case folder
    case image
    case video
    case audio
    case document
    case other
}

public struct RemoteItem: Equatable, Sendable, Codable {
    public let id: RemoteItemID
    public let storageID: StorageID
    public let parentID: RemoteItemID?
    public let name: String
    public let isDirectory: Bool
    public let size: UInt64
    public let modifiedAt: Date?
    public let mediaKind: RemoteMediaKind

    public init(
        id: RemoteItemID,
        storageID: StorageID,
        parentID: RemoteItemID?,
        name: String,
        isDirectory: Bool,
        size: UInt64,
        modifiedAt: Date? = nil,
        mediaKind: RemoteMediaKind? = nil
    ) {
        self.id = id
        self.storageID = storageID
        self.parentID = parentID
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
        self.mediaKind = mediaKind ?? (isDirectory ? .folder : .other)
    }
}

public enum TransferState: String, Equatable, Sendable, Codable {
    case pending
    case inProgress
    case cancellationRequested
    case cancelling
    case recoveryRequired
    case completed
    case cancelled
    case failed
}

public struct TransferProgress: Equatable, Sendable {
    public let operationID: UUID
    public let bytesTransferred: UInt64
    public let totalBytes: UInt64
    public let fractionCompleted: Double
    public let percentage: Double
    public let elapsedSeconds: TimeInterval
    public let bytesPerSecond: Double
    public let state: TransferState
    public let isCancelled: Bool

    public init(
        operationID: UUID,
        bytesTransferred: UInt64,
        totalBytes: UInt64,
        elapsedSeconds: TimeInterval,
        state: TransferState,
        isCancelled: Bool
    ) {
        self.operationID = operationID
        self.bytesTransferred = bytesTransferred
        self.totalBytes = totalBytes
        if totalBytes > 0 {
            let clamped = min(1.0, max(0.0, Double(bytesTransferred) / Double(totalBytes)))
            self.fractionCompleted = clamped
            self.percentage = clamped * 100.0
        } else {
            self.fractionCompleted = (state == .completed) ? 1.0 : 0.0
            self.percentage = (state == .completed) ? 100.0 : 0.0
        }
        let safeElapsed = max(0.0, elapsedSeconds)
        self.elapsedSeconds = safeElapsed
        self.bytesPerSecond = safeElapsed > 0.0 ? Double(bytesTransferred) / safeElapsed : 0.0
        self.state = state
        self.isCancelled = isCancelled
    }

    public var mebibytesPerSecond: Double {
        bytesPerSecond / (1024.0 * 1024.0)
    }
}

public enum CollisionPolicy: String, Equatable, Sendable, Codable {
    case fail
    case skip
    case rename
    case overwrite

    public static let `default`: CollisionPolicy = .fail
}

public enum SessionState: String, Equatable, Sendable {
    case created
    case connecting
    case connected
    case busy
    case recoveryRequired
    case disconnected
    case closed
    case failed
}

public enum TransferError: Error, Equatable, Sendable, LocalizedError {
    case deviceUnavailable(String)
    case deviceBusy(String)
    case deviceDisconnected(String)
    case sessionRecoveryRequired(String)
    case sessionClosed
    case sessionOpenFailed(attempts: Int, underlying: String)
    case storageNotFound(StorageID)
    case itemNotFound(RemoteItemID)
    case destinationAlreadyExists(String)
    case invalidItemName(String)
    case nonEmptyDirectory(RemoteItemID)
    case unsupportedOperation(String)
    case cancelled(partialRemoteItem: RemoteItemID?, localPartialURL: URL?)
    case ioFailure(code: Int32, message: String)
    case invalidLocalFile(String)
    case storageFull

    public var errorDescription: String? {
        switch self {
        case .deviceUnavailable(let reason):
            return "Device unavailable: \(reason)"
        case .deviceBusy(let reason):
            return "Device busy: \(reason)"
        case .deviceDisconnected(let reason):
            return "Device disconnected: \(reason)"
        case .sessionRecoveryRequired(let reason):
            return "Session recovery required: \(reason)"
        case .sessionClosed:
            return "Device session is closed"
        case .sessionOpenFailed(let attempts, let underlying):
            return "Failed to open session after \(attempts) attempt(s): \(underlying)"
        case .storageNotFound(let id):
            return "Storage not found: \(id.rawValue)"
        case .itemNotFound(let id):
            return "Remote item not found: \(id.rawValue)"
        case .destinationAlreadyExists(let name):
            return "Destination already exists: \(name)"
        case .invalidItemName(let name):
            return "Invalid item name: \(name)"
        case .nonEmptyDirectory(let id):
            return "Cannot delete non-empty folder: \(id.rawValue)"
        case .unsupportedOperation(let reason):
            return "Unsupported operation: \(reason)"
        case .cancelled(let remoteID, let localURL):
            return "Transfer cancelled (partialRemote=\(remoteID?.rawValue ?? "none"), partialLocal=\(localURL?.path ?? "none"))"
        case .ioFailure(let code, let message):
            return "I/O failure (\(code)): \(message)"
        case .invalidLocalFile(let reason):
            return "Invalid local file: \(reason)"
        case .storageFull:
            return "Target device storage is full"
        }
    }
}

public final class TransferCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var hooks: [@Sendable () -> Void] = []

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        let callbacks: [@Sendable () -> Void]
        lock.lock()
        if cancelled {
            lock.unlock()
            return
        }
        cancelled = true
        callbacks = hooks
        hooks.removeAll()
        lock.unlock()

        for hook in callbacks {
            hook()
        }
    }

    @discardableResult
    public func registerCancelHook(_ hook: @escaping @Sendable () -> Void) -> Bool {
        lock.lock()
        if cancelled {
            lock.unlock()
            hook()
            return false
        }
        hooks.append(hook)
        lock.unlock()
        return true
    }
}
