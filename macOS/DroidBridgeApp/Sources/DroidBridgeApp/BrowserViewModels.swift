import DroidBridgeTransfer
import Foundation
import UniformTypeIdentifiers

public enum PaneViewMode: String, Codable, CaseIterable, Sendable {
    case list
    case grid

    public var title: String {
        switch self {
        case .list: return "List"
        case .grid: return "Grid"
        }
    }

    public var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        }
    }
}

public enum BrowserPreferencesKeys {
    public static let macViewMode = "droidbridge.viewMode.mac"
    public static let androidViewMode = "droidbridge.viewMode.android"
    public static let gridTileSize = "droidbridge.gridTileSize"
    public static let defaultLocalDirectoryPath = "droidbridge.defaultLocalDirectoryPath"
}

public enum FileTypeFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case photos
    case videos
    case audio
    case documents
    case folders

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "All Items"
        case .photos: return "Photos"
        case .videos: return "Videos"
        case .audio: return "Audio"
        case .documents: return "Documents"
        case .folders: return "Folders"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: return "line.3.horizontal.decrease.circle"
        case .photos: return "photo"
        case .videos: return "film"
        case .audio: return "music.note"
        case .documents: return "doc.text"
        case .folders: return "folder"
        }
    }
}

public enum BrowserSortField: String, CaseIterable, Identifiable, Codable, Sendable {
    case name
    case size
    case dateModified
    case kind

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .name: return "Name"
        case .size: return "Size"
        case .dateModified: return "Date Modified"
        case .kind: return "Kind"
        }
    }
}

public enum BrowserSortOrder: String, Codable, Sendable {
    case ascending
    case descending

    public var toggled: BrowserSortOrder {
        self == .ascending ? .descending : .ascending
    }
}

public struct PaneSortOption: Equatable, Codable, Sendable {
    public var field: BrowserSortField
    public var order: BrowserSortOrder

    public init(field: BrowserSortField = .name, order: BrowserSortOrder = .ascending) {
        self.field = field
        self.order = order
    }
}

public enum FileTypeClassifier {
    private static let documentExtensions: Set<String> = [
        "pdf", "txt", "md", "rtf", "rtfd", "csv", "tsv", "json", "xml", "yaml", "yml",
        "html", "htm", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "pages", "numbers", "key", "odt", "ods", "odp", "log"
    ]
    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp", "dng", "raw", "cr2", "nef", "arw", "svg"
    ]
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "3gp", "wmv", "mts", "ts"
    ]
    private static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff", "wma"
    ]

    public static func category(for item: LocalFileItem) -> FileTypeFilter {
        if item.isDirectory { return .folders }
        let ext = item.url.pathExtension.lowercased()
        let utType = item.contentType ?? UTType(filenameExtension: ext)
        return classify(utType: utType, fileExtension: ext, mediaKind: nil)
    }

    public static func category(for item: RemoteItem) -> FileTypeFilter {
        if item.isDirectory || item.mediaKind == .folder { return .folders }
        let ext = (item.name as NSString).pathExtension.lowercased()
        let utType = UTType(filenameExtension: ext)
        return classify(utType: utType, fileExtension: ext, mediaKind: item.mediaKind)
    }

    public static func kindDescription(for item: LocalFileItem) -> String {
        if item.isDirectory { return "Folder" }
        let ext = item.url.pathExtension.lowercased()
        if let desc = (item.contentType ?? UTType(filenameExtension: ext))?.localizedDescription, !desc.isEmpty {
            return desc.prefix(1).uppercased() + desc.dropFirst()
        }
        return ext.isEmpty ? "Document" : "\(ext.uppercased()) File"
    }

    public static func kindDescription(for item: RemoteItem) -> String {
        if item.isDirectory || item.mediaKind == .folder { return "Folder" }
        let ext = (item.name as NSString).pathExtension.lowercased()
        if let ut = UTType(filenameExtension: ext), let desc = ut.localizedDescription, !desc.isEmpty {
            return desc.prefix(1).uppercased() + desc.dropFirst()
        }
        switch item.mediaKind {
        case .folder: return "Folder"
        case .image: return "Image"
        case .video: return "Video"
        case .audio: return "Audio"
        case .document: return "Document"
        case .other: return ext.isEmpty ? "File" : "\(ext.uppercased()) File"
        }
    }

    private static func classify(
        utType: UTType?,
        fileExtension ext: String,
        mediaKind: RemoteMediaKind?
    ) -> FileTypeFilter {
        // Use explicit MTP object type when available, resolving container ambiguity (e.g. .m4a vs .mp4) with UTType/ext
        if let mediaKind {
            switch mediaKind {
            case .folder:
                return .folders
            case .image:
                return .photos
            case .audio:
                return .audio
            case .video:
                if audioExtensions.contains(ext) || (utType?.conforms(to: .audio) == true) {
                    return .audio
                }
                return .videos
            case .document:
                return .documents
            case .other:
                break
            }
        }

        if let utType {
            if utType.conforms(to: .image) { return .photos }
            if utType.conforms(to: .movie) || utType.conforms(to: .video) { return .videos }
            if utType.conforms(to: .audio) { return .audio }
            if utType.conforms(to: .pdf) || utType.conforms(to: .text) ||
                utType.conforms(to: .spreadsheet) || utType.conforms(to: .presentation) {
                return .documents
            }
        }

        if imageExtensions.contains(ext) { return .photos }
        if videoExtensions.contains(ext) { return .videos }
        if audioExtensions.contains(ext) { return .audio }
        if documentExtensions.contains(ext) { return .documents }
        return .all
    }
}

public enum BrowserFiltering {
    public static func applyLocal(
        items: [LocalFileItem],
        searchQuery: String,
        filter: FileTypeFilter,
        sort: PaneSortOption
    ) -> [LocalFileItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let indexed = items.enumerated().filter { _, item in
            let matchesSearch = trimmed.isEmpty || item.name.localizedCaseInsensitiveContains(trimmed)
            let matchesFilter = (filter == .all) || (FileTypeClassifier.category(for: item) == filter)
            return matchesSearch && matchesFilter
        }

        return indexed.sorted { lhs, rhs in
            compareEntries(
                lhsIndex: lhs.offset,
                lhsIsDir: lhs.element.isDirectory,
                lhsName: lhs.element.name,
                lhsSize: lhs.element.size,
                lhsDate: lhs.element.modifiedAt,
                lhsKind: FileTypeClassifier.kindDescription(for: lhs.element),
                rhsIndex: rhs.offset,
                rhsIsDir: rhs.element.isDirectory,
                rhsName: rhs.element.name,
                rhsSize: rhs.element.size,
                rhsDate: rhs.element.modifiedAt,
                rhsKind: FileTypeClassifier.kindDescription(for: rhs.element),
                sort: sort
            )
        }.map(\.element)
    }

    public static func applyRemote(
        items: [RemoteItem],
        searchQuery: String,
        filter: FileTypeFilter,
        sort: PaneSortOption
    ) -> [RemoteItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let indexed = items.enumerated().filter { _, item in
            let matchesSearch = trimmed.isEmpty || item.name.localizedCaseInsensitiveContains(trimmed)
            let matchesFilter = (filter == .all) || (FileTypeClassifier.category(for: item) == filter)
            return matchesSearch && matchesFilter
        }

        return indexed.sorted { lhs, rhs in
            compareEntries(
                lhsIndex: lhs.offset,
                lhsIsDir: lhs.element.isDirectory,
                lhsName: lhs.element.name,
                lhsSize: lhs.element.size,
                lhsDate: lhs.element.modifiedAt,
                lhsKind: FileTypeClassifier.kindDescription(for: lhs.element),
                rhsIndex: rhs.offset,
                rhsIsDir: rhs.element.isDirectory,
                rhsName: rhs.element.name,
                rhsSize: rhs.element.size,
                rhsDate: rhs.element.modifiedAt,
                rhsKind: FileTypeClassifier.kindDescription(for: rhs.element),
                sort: sort
            )
        }.map(\.element)
    }

    private static func compareEntries(
        lhsIndex: Int,
        lhsIsDir: Bool,
        lhsName: String,
        lhsSize: UInt64,
        lhsDate: Date?,
        lhsKind: String,
        rhsIndex: Int,
        rhsIsDir: Bool,
        rhsName: String,
        rhsSize: UInt64,
        rhsDate: Date?,
        rhsKind: String,
        sort: PaneSortOption
    ) -> Bool {
        if lhsIsDir != rhsIsDir {
            return lhsIsDir && !rhsIsDir
        }

        let cmp: ComparisonResult
        switch sort.field {
        case .name:
            cmp = lhsName.localizedStandardCompare(rhsName)
        case .size:
            if lhsSize == rhsSize {
                cmp = .orderedSame
            } else {
                cmp = lhsSize < rhsSize ? .orderedAscending : .orderedDescending
            }
        case .dateModified:
            switch (lhsDate, rhsDate) {
            case (let l?, let r?):
                cmp = l.compare(r)
            case (_?, nil):
                cmp = .orderedAscending
            case (nil, _?):
                cmp = .orderedDescending
            case (nil, nil):
                cmp = .orderedSame
            }
        case .kind:
            cmp = lhsKind.localizedStandardCompare(rhsKind)
        }

        if cmp != .orderedSame {
            if sort.field == .dateModified && (lhsDate == nil || rhsDate == nil) && (lhsDate != nil || rhsDate != nil) {
                // Keep items with missing date metadata after dated items regardless of sort order
                return cmp == .orderedAscending
            }
            return sort.order == .ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }

        let tieName = lhsName.localizedStandardCompare(rhsName)
        if tieName != .orderedSame {
            return tieName == .orderedAscending
        }
        return lhsIndex < rhsIndex
    }
}
