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
    public let proposedKeepBothName: String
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
        proposedKeepBothName: String? = nil,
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
        self.proposedKeepBothName = proposedKeepBothName ?? incomingName
        self.isDirectory = isDirectory
        self.directionLabel = directionLabel
        self.destinationFolderName = destinationFolderName
        self.existingSize = existingSize
        self.incomingSize = incomingSize
        self.existingModifiedAt = existingModifiedAt
        self.incomingModifiedAt = incomingModifiedAt
        self.remainingQueuedCount = remainingQueuedCount
    }

    public var dialogTitle: String {
        isDirectory ? "Folder already exists" : "File already exists"
    }

    public var dialogMessage: String {
        let kind = isDirectory ? "folder" : "file"
        return "A \(kind) with this name already exists in \"\(destinationFolderName)\"."
    }

    public var showsApplyToAllOption: Bool {
        remainingQueuedCount > 0
    }

    public static func friendlyDateString(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "Today, \(timeOnlyFormatter.string(from: date))"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday, \(timeOnlyFormatter.string(from: date))"
        }
        return fullDateFormatter.string(from: date)
    }

    private static let timeOnlyFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateStyle = .none
        fmt.timeStyle = .short
        return fmt
    }()

    private static let fullDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        fmt.timeStyle = .short
        return fmt
    }()
}
