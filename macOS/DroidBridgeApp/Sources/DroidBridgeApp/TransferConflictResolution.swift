import Foundation

public enum TransferConflictAction: String, Equatable, Sendable {
    case keepBoth
    case skip
    case cancel
}

public struct TransferConflictResolution: Equatable, Sendable {
    public let action: TransferConflictAction
    public let applyToRemainingInBatch: Bool

    public init(action: TransferConflictAction, applyToRemainingInBatch: Bool = false) {
        self.action = action
        self.applyToRemainingInBatch = applyToRemainingInBatch
    }
}

public struct TransferConflictInfo: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let existingName: String
    public let incomingName: String
    public let isDirectory: Bool
    public let directionLabel: String
    public let destinationFolderName: String
    public let existingSize: UInt64?
    public let incomingSize: UInt64?
    public let existingModifiedAt: Date?
    public let incomingModifiedAt: Date?
    public let remainingQueuedCount: Int

    public init(
        id: UUID = UUID(),
        existingName: String,
        incomingName: String,
        isDirectory: Bool,
        directionLabel: String,
        destinationFolderName: String,
        existingSize: UInt64?,
        incomingSize: UInt64?,
        existingModifiedAt: Date?,
        incomingModifiedAt: Date?,
        remainingQueuedCount: Int
    ) {
        self.id = id
        self.existingName = existingName
        self.incomingName = incomingName
        self.isDirectory = isDirectory
        self.directionLabel = directionLabel
        self.destinationFolderName = destinationFolderName
        self.existingSize = existingSize
        self.incomingSize = incomingSize
        self.existingModifiedAt = existingModifiedAt
        self.incomingModifiedAt = incomingModifiedAt
        self.remainingQueuedCount = remainingQueuedCount
    }
}
