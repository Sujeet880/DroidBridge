import DroidBridgeTransfer
import Foundation
import UniformTypeIdentifiers

public struct LocalFileItem: Identifiable, Hashable, Sendable {
    public let id: URL
    public let name: String
    public let isDirectory: Bool
    public let size: UInt64
    public let modifiedAt: Date?
    public let contentType: UTType?

    public var url: URL { id }

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        size: UInt64,
        modifiedAt: Date?,
        contentType: UTType? = nil
    ) {
        self.id = url
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
        self.contentType = contentType ?? UTType(filenameExtension: url.pathExtension)
    }
}

public struct MacQuickLocation: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case favorite
        case volume
    }

    public let id: URL
    public let title: String
    public let systemImage: String
    public let url: URL
    public let kind: Kind

    public init(title: String, systemImage: String, url: URL, kind: Kind) {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        self.id = canonical
        self.title = title
        self.systemImage = systemImage
        self.url = canonical
        self.kind = kind
    }
}

public enum LocalBrowserService {
    public static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.resolvingSymlinksInPath()
    }

    public static func favoriteLocations(fileManager: FileManager = .default) -> [MacQuickLocation] {
        var result: [MacQuickLocation] = []
        let home = fileManager.homeDirectoryForCurrentUser.standardizedFileURL.resolvingSymlinksInPath()
        result.append(MacQuickLocation(title: "Home", systemImage: "house", url: home, kind: .favorite))

        let specs: [(FileManager.SearchPathDirectory, String, String)] = [
            (.desktopDirectory, "Desktop", "menubar.dock.rectangle"),
            (.documentDirectory, "Documents", "doc.text"),
            (.downloadsDirectory, "Downloads", "arrow.down.circle"),
            (.picturesDirectory, "Pictures", "photo"),
            (.moviesDirectory, "Movies", "film"),
            (.musicDirectory, "Music", "music.note")
        ]

        for (directory, title, icon) in specs {
            if let url = fileManager.urls(for: directory, in: .userDomainMask).first {
                let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
                if fileManager.fileExists(atPath: canonical.path) {
                    result.append(MacQuickLocation(title: title, systemImage: icon, url: canonical, kind: .favorite))
                }
            }
        }
        return result
    }

    public static func mountedVolumeLocations(fileManager: FileManager = .default) -> [MacQuickLocation] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeIsBrowsableKey,
            .volumeIsRootFileSystemKey,
            .volumeIsInternalKey,
            .volumeIsEjectableKey,
            .volumeIsRemovableKey
        ]

        let urls = fileManager.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) ?? []

        var locations: [MacQuickLocation] = []
        var seenPaths: Set<String> = []

        for url in urls {
            let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
            guard !seenPaths.contains(canonical.path) else { continue }
            // Exclude system/pseudo mount points under /System or /private
            if canonical.path.hasPrefix("/System/") || canonical.path.hasPrefix("/private/") {
                continue
            }

            let values = try? canonical.resourceValues(forKeys: Set(keys))
            let isRoot = values?.volumeIsRootFileSystem ?? (canonical.path == "/")
            let isBrowsable = values?.volumeIsBrowsable ?? true
            guard isRoot || isBrowsable else { continue }

            let rawName = values?.volumeName
            let displayName: String
            if let rawName, !rawName.isEmpty {
                displayName = rawName
            } else if canonical.path == "/" {
                displayName = "Computer"
            } else {
                displayName = canonical.lastPathComponent
            }

            let isExternal = (values?.volumeIsRemovable == true) || (values?.volumeIsEjectable == true) || (values?.volumeIsInternal == false)
            let icon = isExternal ? "externaldrive" : "internaldrive"
            seenPaths.insert(canonical.path)
            locations.append(MacQuickLocation(title: displayName, systemImage: icon, url: canonical, kind: .volume))
        }

        return locations.sorted { lhs, rhs in
            if lhs.url.path == "/" && rhs.url.path != "/" { return true }
            if rhs.url.path == "/" && lhs.url.path != "/" { return false }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    public static func breadcrumbSegments(
        for directory: URL,
        homeDirectory: URL = defaultDirectory()
    ) -> [LocalBreadcrumbSegment] {
        let canonical = directory.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalHome = homeDirectory.standardizedFileURL.resolvingSymlinksInPath()

        let homePath = canonicalHome.path
        let dirPath = canonical.path

        if dirPath == homePath {
            return [LocalBreadcrumbSegment(title: "Home", url: canonicalHome)]
        }

        if dirPath.hasPrefix(homePath + "/") {
            let relative = String(dirPath.dropFirst(homePath.count + 1))
            let parts = relative.split(separator: "/").map(String.init)
            var segments = [LocalBreadcrumbSegment(title: "Home", url: canonicalHome)]
            var cursor = canonicalHome
            for part in parts {
                cursor = cursor.appendingPathComponent(part, isDirectory: true)
                segments.append(LocalBreadcrumbSegment(title: part, url: cursor))
            }
            return segments
        }

        if dirPath == "/" {
            return [LocalBreadcrumbSegment(title: "Computer", url: URL(fileURLWithPath: "/"))]
        }

        let components = canonical.pathComponents
        var segments: [LocalBreadcrumbSegment] = []
        var cursor = URL(fileURLWithPath: "/")
        for component in components {
            if component == "/" {
                segments.append(LocalBreadcrumbSegment(title: "Computer", url: cursor))
            } else {
                cursor = cursor.appendingPathComponent(component, isDirectory: true)
                segments.append(LocalBreadcrumbSegment(title: component, url: cursor))
            }
        }
        return segments
    }

    public static func isPermissionError(_ error: Error) -> Bool {
        if let cocoa = error as? CocoaError {
            return cocoa.code == .fileReadNoPermission || cocoa.code == .fileWriteNoPermission
        }
        let nsErr = error as NSError
        if nsErr.domain == NSPOSIXErrorDomain {
            return nsErr.code == Int(EACCES) || nsErr.code == Int(EPERM)
        }
        return false
    }

    public static func listDirectory(at url: URL) async throws -> [LocalFileItem] {
        let canonicalDir = url.standardizedFileURL.resolvingSymlinksInPath()
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let keys: [URLResourceKey] = [
                .nameKey,
                .isDirectoryKey,
                .fileSizeKey,
                .contentModificationDateKey,
                .contentTypeKey
            ]
            let entries = try fm.contentsOfDirectory(
                at: canonicalDir,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )

            var items: [LocalFileItem] = []
            items.reserveCapacity(entries.count)

            for entry in entries {
                let canonical = entry.standardizedFileURL.resolvingSymlinksInPath()
                let values = try? canonical.resourceValues(forKeys: Set(keys))
                let isDir = values?.isDirectory ?? false
                let name = values?.name ?? canonical.lastPathComponent
                let size = isDir ? 0 : UInt64(max(0, values?.fileSize ?? 0))
                let modified = values?.contentModificationDate
                let contentType = values?.contentType
                items.append(
                    LocalFileItem(
                        url: canonical,
                        name: name,
                        isDirectory: isDir,
                        size: size,
                        modifiedAt: modified,
                        contentType: contentType
                    )
                )
            }

            return items.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }.value
    }

    public static func createFolder(
        named name: String,
        in directory: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        try CollisionResolver.validateItemName(name)
        let parent = directory.standardizedFileURL.resolvingSymlinksInPath()
        let destination = parent.appendingPathComponent(name, isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) {
            throw TransferError.destinationAlreadyExists(name)
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: false)
        return destination.standardizedFileURL.resolvingSymlinksInPath()
    }

    public static func renameItem(
        at url: URL,
        to newName: String,
        fileManager: FileManager = .default
    ) throws -> URL {
        try CollisionResolver.validateItemName(newName)
        let source = url.standardizedFileURL.resolvingSymlinksInPath()
        let parent = source.deletingLastPathComponent()
        let destination = parent.appendingPathComponent(newName)
        if source.path == destination.path {
            return source
        }
        if fileManager.fileExists(atPath: destination.path) {
            throw TransferError.destinationAlreadyExists(newName)
        }
        try fileManager.moveItem(at: source, to: destination)
        return destination.standardizedFileURL.resolvingSymlinksInPath()
    }

    public static func trashItems(
        _ urls: [URL],
        fileManager: FileManager = .default
    ) throws {
        for rawURL in urls {
            let canonical = rawURL.standardizedFileURL.resolvingSymlinksInPath()
            var trashedURL: NSURL?
            try fileManager.trashItem(at: canonical, resultingItemURL: &trashedURL)
        }
    }

    public static func copyItems(
        _ rawURLs: [URL],
        toDirectory directory: URL,
        collisionPolicy: CollisionPolicy = .fail
    ) async throws -> [URL] {
        let destDir = directory.standardizedFileURL.resolvingSymlinksInPath()
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var created: [URL] = []
            for rawURL in rawURLs {
                let source = rawURL.standardizedFileURL.resolvingSymlinksInPath()
                guard fm.fileExists(atPath: source.path) else {
                    throw TransferError.invalidLocalFile("Source item no longer exists: \(source.lastPathComponent)")
                }
                let desired = destDir.appendingPathComponent(source.lastPathComponent)
                // Copying into the same folder without overwriting uses explicit collision policy
                let resolved = try CollisionResolver.resolveLocalDestination(
                    desiredURL: desired,
                    policy: collisionPolicy,
                    fileManager: fm
                )
                guard resolved.shouldTransfer else { continue }
                try fm.copyItem(at: source, to: resolved.url)
                created.append(resolved.url.standardizedFileURL.resolvingSymlinksInPath())
            }
            return created
        }.value
    }
}
