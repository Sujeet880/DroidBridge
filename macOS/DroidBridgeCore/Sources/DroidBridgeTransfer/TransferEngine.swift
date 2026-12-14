import Foundation

public protocol TransferEngine: Sendable {
    func discoverDevices() async throws -> [DeviceInfo]
    func openSession(for deviceID: DeviceID) async throws -> any DeviceSession
}

public protocol DeviceSession: Sendable {
    var deviceInfo: DeviceInfo { get }
    var state: SessionState { get }

    func close() async
    func listStorages() async throws -> [StorageInfo]
    func listItems(in storageID: StorageID, parent: RemoteItemID?) async throws -> [RemoteItem]
    func metadata(for itemID: RemoteItemID) async throws -> RemoteItem
    func createFolder(named name: String, in storageID: StorageID, parent: RemoteItemID?) async throws -> RemoteItem
    func rename(itemID: RemoteItemID, to newName: String) async throws -> RemoteItem
    func delete(itemID: RemoteItemID) async throws
    func fetchThumbnailData(for itemID: RemoteItemID) async throws -> Data?

    func downloadFile(
        itemID: RemoteItemID,
        to localURL: URL,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> URL

    func uploadFile(
        from localURL: URL,
        toStorage storageID: StorageID,
        parent: RemoteItemID?,
        remoteName: String?,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> RemoteItem
}

public extension DeviceSession {
    func fetchThumbnailData(for itemID: RemoteItemID) async throws -> Data? {
        nil
    }

    func downloadFile(
        itemID: RemoteItemID,
        to localURL: URL,
        collisionPolicy: CollisionPolicy = .default,
        cancellation: TransferCancellationToken? = nil,
        progress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> URL {
        try await downloadFile(
            itemID: itemID,
            to: localURL,
            collisionPolicy: collisionPolicy,
            cancellation: cancellation,
            progress: progress
        )
    }

    func uploadFile(
        from localURL: URL,
        toStorage storageID: StorageID,
        parent: RemoteItemID?,
        remoteName: String? = nil,
        collisionPolicy: CollisionPolicy = .default,
        cancellation: TransferCancellationToken? = nil,
        progress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> RemoteItem {
        try await uploadFile(
            from: localURL,
            toStorage: storageID,
            parent: parent,
            remoteName: remoteName,
            collisionPolicy: collisionPolicy,
            cancellation: cancellation,
            progress: progress
        )
    }
}
