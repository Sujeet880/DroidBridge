import Foundation

public enum CollisionResolver {
    public static func validateItemName(_ name: String) throws {
        if name.isEmpty || name == "." || name == ".." || name.contains("/") || name.contains("\0") {
            throw TransferError.invalidItemName(name)
        }
    }

    public static func uniqueName(baseName: String, existingNames: Set<String>) -> String {
        if !existingNames.contains(baseName) {
            return baseName
        }
        let nsName = baseName as NSString
        let ext = nsName.pathExtension
        let stem = ext.isEmpty ? baseName : nsName.deletingPathExtension
        var index = 1
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            if !existingNames.contains(candidate) {
                return candidate
            }
            index += 1
        }
    }

    public static func resolveLocalDestination(
        desiredURL: URL,
        policy: CollisionPolicy,
        fileManager: FileManager = .default
    ) throws -> (url: URL, shouldTransfer: Bool, replaceExisting: Bool) {
        guard fileManager.fileExists(atPath: desiredURL.path) else {
            return (desiredURL, true, false)
        }

        switch policy {
        case .fail:
            throw TransferError.destinationAlreadyExists(desiredURL.lastPathComponent)
        case .skip:
            return (desiredURL, false, false)
        case .overwrite:
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: desiredURL.path, isDirectory: &isDir), isDir.boolValue {
                throw TransferError.destinationAlreadyExists(desiredURL.lastPathComponent)
            }
            return (desiredURL, true, true)
        case .rename:
            let parentDir = desiredURL.deletingLastPathComponent()
            let existing = (try? fileManager.contentsOfDirectory(atPath: parentDir.path)) ?? []
            let nextName = uniqueName(baseName: desiredURL.lastPathComponent, existingNames: Set(existing))
            return (parentDir.appendingPathComponent(nextName), true, false)
        }
    }
}

public struct RecursiveTransferSummary: Equatable, Sendable {
    public let foldersCreated: Int
    public let filesTransferred: Int
    public let filesSkipped: Int
    public let bytesTransferred: UInt64
}

public extension DeviceSession {
    func uploadDirectory(
        from localDirectory: URL,
        toStorage storageID: StorageID,
        parent: RemoteItemID?,
        remoteFolderName: String? = nil,
        collisionPolicy: CollisionPolicy = .default,
        cancellation: TransferCancellationToken? = nil,
        progress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> (rootFolder: RemoteItem, summary: RecursiveTransferSummary) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: localDirectory.path, isDirectory: &isDir), isDir.boolValue else {
            throw TransferError.invalidLocalFile("Source directory does not exist: \(localDirectory.path)")
        }

        let targetName = remoteFolderName ?? localDirectory.lastPathComponent
        try CollisionResolver.validateItemName(targetName)

        var foldersCreated = 0
        var filesTransferred = 0
        var filesSkipped = 0
        var bytesTransferred: UInt64 = 0

        func ensureRemoteFolder(name: String, parentID: RemoteItemID?) async throws -> RemoteItem {
            let existing = try await listItems(in: storageID, parent: parentID)
            if let match = existing.first(where: { $0.name == name }) {
                if !match.isDirectory {
                    throw TransferError.destinationAlreadyExists(name)
                }
                switch collisionPolicy {
                case .fail:
                    throw TransferError.destinationAlreadyExists(name)
                case .skip, .overwrite:
                    return match
                case .rename:
                    let unique = CollisionResolver.uniqueName(
                        baseName: name,
                        existingNames: Set(existing.map(\.name))
                    )
                    foldersCreated += 1
                    return try await createFolder(named: unique, in: storageID, parent: parentID)
                }
            }
            foldersCreated += 1
            return try await createFolder(named: name, in: storageID, parent: parentID)
        }

        func walk(localDir: URL, remoteParent: RemoteItemID?) async throws {
            if cancellation?.isCancelled == true {
                throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
            }
            let contents = try fm.contentsOfDirectory(
                at: localDir,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }

            for entry in contents {
                if cancellation?.isCancelled == true {
                    throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
                }
                let values = try entry.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if values.isDirectory == true {
                    let subFolder = try await ensureRemoteFolder(
                        name: entry.lastPathComponent,
                        parentID: remoteParent
                    )
                    try await walk(localDir: entry, remoteParent: subFolder.id)
                } else {
                    let existing = try await listItems(in: storageID, parent: remoteParent)
                    let alreadyExists = existing.contains { $0.name == entry.lastPathComponent }
                    let uploaded = try await uploadFile(
                        from: entry,
                        toStorage: storageID,
                        parent: remoteParent,
                        remoteName: entry.lastPathComponent,
                        collisionPolicy: collisionPolicy,
                        cancellation: cancellation,
                        progress: progress
                    )
                    if alreadyExists && collisionPolicy == .skip {
                        filesSkipped += 1
                    } else {
                        filesTransferred += 1
                        bytesTransferred += uploaded.size
                    }
                }
            }
        }

        let rootFolder = try await ensureRemoteFolder(name: targetName, parentID: parent)
        try await walk(localDir: localDirectory, remoteParent: rootFolder.id)

        let summary = RecursiveTransferSummary(
            foldersCreated: foldersCreated,
            filesTransferred: filesTransferred,
            filesSkipped: filesSkipped,
            bytesTransferred: bytesTransferred
        )
        return (rootFolder, summary)
    }

    func downloadDirectory(
        itemID: RemoteItemID,
        to localParentDirectory: URL,
        collisionPolicy: CollisionPolicy = .default,
        cancellation: TransferCancellationToken? = nil,
        progress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> (localRoot: URL, summary: RecursiveTransferSummary) {
        let fm = FileManager.default
        let rootMeta = try await metadata(for: itemID)
        guard rootMeta.isDirectory else {
            throw TransferError.invalidItemName("Remote item is not a folder: \(rootMeta.name)")
        }

        try fm.createDirectory(at: localParentDirectory, withIntermediateDirectories: true)

        var foldersCreated = 0
        var filesTransferred = 0
        var filesSkipped = 0
        var bytesTransferred: UInt64 = 0

        func resolveFolderURL(named name: String, under parentURL: URL) throws -> URL {
            let candidate = parentURL.appendingPathComponent(name, isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDir) {
                if !isDir.boolValue {
                    throw TransferError.destinationAlreadyExists(name)
                }
                switch collisionPolicy {
                case .fail:
                    throw TransferError.destinationAlreadyExists(name)
                case .skip, .overwrite:
                    return candidate
                case .rename:
                    let existing = (try? fm.contentsOfDirectory(atPath: parentURL.path)) ?? []
                    let unique = CollisionResolver.uniqueName(baseName: name, existingNames: Set(existing))
                    let renamed = parentURL.appendingPathComponent(unique, isDirectory: true)
                    try fm.createDirectory(at: renamed, withIntermediateDirectories: true)
                    foldersCreated += 1
                    return renamed
                }
            }
            try fm.createDirectory(at: candidate, withIntermediateDirectories: true)
            foldersCreated += 1
            return candidate
        }

        func walk(remoteFolder: RemoteItem, localDir: URL) async throws {
            if cancellation?.isCancelled == true {
                throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
            }
            let children = try await listItems(in: remoteFolder.storageID, parent: remoteFolder.id)
                .sorted { $0.name < $1.name }

            for child in children {
                if cancellation?.isCancelled == true {
                    throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
                }
                if child.isDirectory {
                    let subDir = try resolveFolderURL(named: child.name, under: localDir)
                    try await walk(remoteFolder: child, localDir: subDir)
                } else {
                    let targetFileURL = localDir.appendingPathComponent(child.name, isDirectory: false)
                    let existedBefore = fm.fileExists(atPath: targetFileURL.path)
                    let finalURL = try await downloadFile(
                        itemID: child.id,
                        to: targetFileURL,
                        collisionPolicy: collisionPolicy,
                        cancellation: cancellation,
                        progress: progress
                    )
                    if existedBefore && collisionPolicy == .skip {
                        filesSkipped += 1
                    } else {
                        filesTransferred += 1
                        let attrs = try fm.attributesOfItem(atPath: finalURL.path)
                        bytesTransferred += (attrs[.size] as? NSNumber)?.uint64Value ?? child.size
                    }
                }
            }
        }

        let localRoot = try resolveFolderURL(named: rootMeta.name, under: localParentDirectory)
        try await walk(remoteFolder: rootMeta, localDir: localRoot)

        let summary = RecursiveTransferSummary(
            foldersCreated: foldersCreated,
            filesTransferred: filesTransferred,
            filesSkipped: filesSkipped,
            bytesTransferred: bytesTransferred
        )
        return (localRoot, summary)
    }

    func deleteRecursively(itemID: RemoteItemID) async throws {
        let meta = try await metadata(for: itemID)
        if !meta.isDirectory {
            try await delete(itemID: itemID)
            return
        }

        let children = try await listItems(in: meta.storageID, parent: meta.id)
        for child in children {
            if child.isDirectory {
                try await deleteRecursively(itemID: child.id)
            } else {
                try await delete(itemID: child.id)
            }
        }
        try await delete(itemID: meta.id)
    }
}
