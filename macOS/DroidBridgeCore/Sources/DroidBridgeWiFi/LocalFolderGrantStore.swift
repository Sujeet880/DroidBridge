import Foundation

public enum FolderGrantAccessLevel: String, Codable, Equatable, Sendable {
    case readOnly = "read_only"
    case readWrite = "read_write"
}

public struct LocalFolderGrantRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID { grantId }
    public let grantId: UUID
    public let pairId: UUID
    public let name: String
    public var access: FolderGrantAccessLevel
    public var allowDelete: Bool
    public let createdAtEpochMs: Int64
    public let bookmarkData: Data?
    public let fallbackRootPath: String

    public init(
        grantId: UUID = UUID(),
        pairId: UUID,
        name: String,
        access: FolderGrantAccessLevel = .readOnly,
        allowDelete: Bool = false,
        createdAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        bookmarkData: Data? = nil,
        fallbackRootPath: String
    ) {
        self.grantId = grantId
        self.pairId = pairId
        self.name = name
        self.access = access
        self.allowDelete = allowDelete
        self.createdAtEpochMs = createdAtEpochMs
        self.bookmarkData = bookmarkData
        self.fallbackRootPath = fallbackRootPath
    }
}

public enum LocalGrantPathError: Error, Equatable, Sendable {
    case grantNotFound
    case crossPairDenied
    case readOnlyDenied
    case deleteDenied
    case notADirectory
    case invalidRelativePath
    case depthExceeded
    case symlinkEscape
}

/// Purely local, pair-scoped folder authorization and symlink-safe path containment store.
/// Kept off the wire until the finalized Phase 3 protocol is merged to `main`.
public final class LocalFolderGrantStore: @unchecked Sendable {
    public static let maxRelativeDepth = 32

    private let storageURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private var grants: [LocalFolderGrantRecord]

    public init(
        storageURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.storageURL = appSupport
                .appendingPathComponent("DroidBridge", isDirectory: true)
                .appendingPathComponent("mac_folder_grants.json")
        }
        if let raw = try? Data(contentsOf: self.storageURL),
           let decoded = try? JSONDecoder().decode([LocalFolderGrantRecord].self, from: raw) {
            self.grants = decoded
        } else {
            self.grants = []
        }
    }

    public static func validateRelativeSegments(_ segments: [String]) throws {
        guard segments.count <= maxRelativeDepth else {
            throw LocalGrantPathError.depthExceeded
        }
        for segment in segments {
            guard !segment.isEmpty, segment != ".", segment != ".." else {
                throw LocalGrantPathError.invalidRelativePath
            }
            if segment.contains("/") || segment.contains("\\") || segment.contains("\0") {
                throw LocalGrantPathError.invalidRelativePath
            }
            for scalar in segment.unicodeScalars where scalar.value < 0x20 || scalar.value == 0x7F {
                throw LocalGrantPathError.invalidRelativePath
            }
        }
    }

    @discardableResult
    public func addGrant(
        pairId: UUID,
        folderURL: URL,
        access: FolderGrantAccessLevel = .readOnly,
        allowDelete: Bool = false,
        createSecurityScopedBookmark: Bool = true
    ) throws -> LocalFolderGrantRecord {
        let canonical = folderURL.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: canonical.path, isDirectory: &isDir), isDir.boolValue else {
            throw LocalGrantPathError.notADirectory
        }

        let bookmark: Data? = createSecurityScopedBookmark
            ? try? canonical.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            : nil

        let displayName = fileManager.displayName(atPath: canonical.path)
        let name = displayName.isEmpty ? canonical.lastPathComponent : displayName

        return try lock.withLock {
            if let existingIdx = grants.firstIndex(where: { $0.pairId == pairId && $0.fallbackRootPath == canonical.path }) {
                grants[existingIdx].access = access
                grants[existingIdx].allowDelete = allowDelete
                try persistLocked()
                return grants[existingIdx]
            }
            let record = LocalFolderGrantRecord(
                pairId: pairId,
                name: name,
                access: access,
                allowDelete: allowDelete,
                bookmarkData: bookmark,
                fallbackRootPath: canonical.path
            )
            grants.append(record)
            try persistLocked()
            return record
        }
    }

    public func listGrants(for pairId: UUID) -> [LocalFolderGrantRecord] {
        lock.withLock {
            grants.filter { $0.pairId == pairId }
        }
    }

    @discardableResult
    public func setAccessLevel(grantId: UUID, pairId: UUID, access: FolderGrantAccessLevel) throws -> LocalFolderGrantRecord {
        try lock.withLock {
            guard let idx = grants.firstIndex(where: { $0.grantId == grantId }) else {
                throw LocalGrantPathError.grantNotFound
            }
            guard grants[idx].pairId == pairId else {
                throw LocalGrantPathError.crossPairDenied
            }
            grants[idx].access = access
            if access == .readOnly {
                grants[idx].allowDelete = false
            }
            try persistLocked()
            return grants[idx]
        }
    }

    @discardableResult
    public func setAllowDelete(grantId: UUID, pairId: UUID, allowDelete: Bool) throws -> LocalFolderGrantRecord {
        try lock.withLock {
            guard let idx = grants.firstIndex(where: { $0.grantId == grantId }) else {
                throw LocalGrantPathError.grantNotFound
            }
            guard grants[idx].pairId == pairId else {
                throw LocalGrantPathError.crossPairDenied
            }
            if allowDelete && grants[idx].access != .readWrite {
                throw LocalGrantPathError.readOnlyDenied
            }
            grants[idx].allowDelete = allowDelete
            try persistLocked()
            return grants[idx]
        }
    }

    @discardableResult
    public func revokeGrant(grantId: UUID, pairId: UUID) throws -> Bool {
        try lock.withLock {
            guard let idx = grants.firstIndex(where: { $0.grantId == grantId }) else {
                return false
            }
            guard grants[idx].pairId == pairId else {
                throw LocalGrantPathError.crossPairDenied
            }
            grants.remove(at: idx)
            try persistLocked()
            return true
        }
    }

    public func revokeAllGrants(for pairId: UUID) throws {
        try lock.withLock {
            let before = grants.count
            grants.removeAll { $0.pairId == pairId }
            if grants.count != before {
                try persistLocked()
            }
        }
    }

    public func resolvePath(
        _ segments: [String],
        inGrant grantId: UUID,
        pairId: UUID,
        requireWrite: Bool = false,
        requireDelete: Bool = false
    ) throws -> URL {
        try Self.validateRelativeSegments(segments)

        let record: LocalFolderGrantRecord = try lock.withLock {
            guard let found = grants.first(where: { $0.grantId == grantId }) else {
                throw LocalGrantPathError.grantNotFound
            }
            guard found.pairId == pairId else {
                throw LocalGrantPathError.crossPairDenied
            }
            if (requireWrite || requireDelete) && found.access != .readWrite {
                throw LocalGrantPathError.readOnlyDenied
            }
            if requireDelete && !found.allowDelete {
                throw LocalGrantPathError.deleteDenied
            }
            return found
        }

        let resolvedRoot = resolveRootURL(for: record)
        let didAccess = resolvedRoot.startAccessingSecurityScopedResource()
        let rootURL = resolvedRoot.standardizedFileURL.resolvingSymlinksInPath()
        defer { if didAccess { resolvedRoot.stopAccessingSecurityScopedResource() } }
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw LocalGrantPathError.notADirectory
        }

        var current = rootURL
        for segment in segments {
            current = current.appendingPathComponent(segment, isDirectory: false)
            if fileManager.fileExists(atPath: current.path) {
                let resolved = current.resolvingSymlinksInPath()
                guard isURL(resolved, insideRoot: rootURL) else {
                    throw LocalGrantPathError.symlinkEscape
                }
                current = resolved
            }
        }
        guard isURL(current, insideRoot: rootURL) else {
            throw LocalGrantPathError.symlinkEscape
        }
        return current
    }

    public func withAccessibleGrantRoot<T>(
        grantId: UUID,
        pairId: UUID,
        requireWrite: Bool = false,
        requireDelete: Bool = false,
        _ body: (_ record: LocalFolderGrantRecord, _ rootURL: URL) throws -> T
    ) throws -> T {
        let record: LocalFolderGrantRecord = try lock.withLock {
            guard let found = grants.first(where: { $0.grantId == grantId }) else {
                throw LocalGrantPathError.grantNotFound
            }
            guard found.pairId == pairId else {
                throw LocalGrantPathError.crossPairDenied
            }
            if (requireWrite || requireDelete) && found.access != .readWrite {
                throw LocalGrantPathError.readOnlyDenied
            }
            if requireDelete && !found.allowDelete {
                throw LocalGrantPathError.deleteDenied
            }
            return found
        }
        let scopedURL = resolveRootURL(for: record)
        let started = scopedURL.startAccessingSecurityScopedResource()
        defer { if started { scopedURL.stopAccessingSecurityScopedResource() } }
        let canonical = scopedURL.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: canonical.path, isDirectory: &isDir), isDir.boolValue else {
            throw LocalGrantPathError.notADirectory
        }
        return try body(record, canonical)
    }

    private func resolveRootURL(for record: LocalFolderGrantRecord) -> URL {
        if let bookmarkData = record.bookmarkData {
            var stale = false
            if let bookmarked = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                return bookmarked
            }
        }
        return URL(fileURLWithPath: record.fallbackRootPath, isDirectory: true)
    }

    private func isURL(_ candidate: URL, insideRoot root: URL) -> Bool {
        let rootComps = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let candComps = candidate.standardizedFileURL.pathComponents
        guard candComps.count >= rootComps.count else { return false }
        return Array(candComps.prefix(rootComps.count)) == rootComps
    }

    private func persistLocked() throws {
        let dir = storageURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(grants)
        try data.write(to: storageURL, options: [.atomic])
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
    }
}
