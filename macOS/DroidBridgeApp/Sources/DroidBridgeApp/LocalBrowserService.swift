import Foundation

public struct LocalFileItem: Identifiable, Hashable, Sendable {
    public let id: URL
    public let name: String
    public let isDirectory: Bool
    public let size: UInt64
    public let modifiedAt: Date?

    public var url: URL { id }

    public init(url: URL, name: String, isDirectory: Bool, size: UInt64, modifiedAt: Date?) {
        self.id = url
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
    }
}

public enum LocalBrowserService {
    public static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    public static func listDirectory(at url: URL) async throws -> [LocalFileItem] {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let keys: [URLResourceKey] = [
                .nameKey,
                .isDirectoryKey,
                .fileSizeKey,
                .contentModificationDateKey
            ]
            let entries = try fm.contentsOfDirectory(
                at: url,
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
                items.append(
                    LocalFileItem(
                        url: canonical,
                        name: name,
                        isDirectory: isDir,
                        size: size,
                        modifiedAt: modified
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
}
