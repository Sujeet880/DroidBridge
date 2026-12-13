import DroidBridgeTransfer
import Foundation
import UniformTypeIdentifiers

public extension UTType {
    static let droidBridgeLocalBatch = UTType(exportedAs: "com.droidbridge.macos.local-drag-batch", conformingTo: .data)
    static let droidBridgeRemoteBatch = UTType(exportedAs: "com.droidbridge.macos.remote-drag-batch", conformingTo: .data)
}

public struct LocalDragBatchPayload: Codable, Equatable, Sendable {
    public let paths: [String]

    public init(urls: [URL]) {
        self.paths = urls.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
    }

    public var urls: [URL] {
        paths.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath() }
    }
}

public struct RemoteDragBatchPayload: Codable, Equatable, Sendable {
    public let sessionToken: UUID
    public let deviceID: DeviceID
    public let storageID: StorageID
    public let itemIDs: [RemoteItemID]

    public init(sessionToken: UUID, deviceID: DeviceID, storageID: StorageID, itemIDs: [RemoteItemID]) {
        self.sessionToken = sessionToken
        self.deviceID = deviceID
        self.storageID = storageID
        self.itemIDs = itemIDs
    }
}

public enum DragDropValidator {
    public static func extractAccessibleLocalURLs(from rawURLs: [URL], fileManager: FileManager = .default) -> [URL] {
        var result: [URL] = []
        var seen: Set<String> = []
        for url in rawURLs where url.isFileURL {
            let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
            guard !seen.contains(canonical.path),
                  fileManager.fileExists(atPath: canonical.path),
                  fileManager.isReadableFile(atPath: canonical.path) else {
                continue
            }
            seen.insert(canonical.path)
            result.append(canonical)
        }
        return result
    }

    public static func validateRemotePayload(
        _ payload: RemoteDragBatchPayload,
        activeSessionToken: UUID?,
        activeDeviceID: DeviceID?,
        isSessionReady: Bool
    ) -> Bool {
        guard isSessionReady,
              let activeSessionToken,
              let activeDeviceID,
              payload.sessionToken == activeSessionToken,
              payload.deviceID == activeDeviceID,
              !payload.itemIDs.isEmpty else {
            return false
        }
        return true
    }
}

public actor DropDeduplicator {
    private var lastProcessedStamp: CFAbsoluteTime = 0

    public init() {}

    public func shouldAccept(minimumInterval: CFAbsoluteTime = 0.2) -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastProcessedStamp < minimumInterval {
            return false
        }
        lastProcessedStamp = now
        return true
    }
}
