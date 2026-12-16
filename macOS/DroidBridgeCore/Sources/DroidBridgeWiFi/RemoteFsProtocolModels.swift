import Foundation

public enum RemoteFsProtocol {
    public static let capabilityRemoteFsV1 = "remote_fs_v1"
    public static let capabilityTransferV1 = "transfer_v1"
    public static let defaultListLimit = 100
    public static let maxListLimit = 500
    public static let maxQueryLength = 128
    public static let cursorTTLSeconds: TimeInterval = 5 * 60
    public static let minThumbnailSize = 64
    public static let maxThumbnailSize = 512
    public static let defaultThumbnailSize = 256
    public static let maxThumbnailBytes = 256 * 1024
    public static let maxRelayQueuePerPair = 16
    public static let maxRelayWaitMs = 15_000
    public static let relayCommandTTLSeconds: TimeInterval = 30
    public static let relayMetadataTimeoutSeconds: TimeInterval = 15
    public static let relayStreamStartTimeoutSeconds: TimeInterval = 30
    public static let previewConfirmThresholdBytes: Int64 = 26_214_400
    public static let previewMaxStagedBytes: Int64 = 134_217_728
    public static let maxRemoteFsStreamsPerPair = 2
}

public struct RemoteGrantDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String { grantId }
    public let grantId: String
    public let name: String
    public let access: String
    public let allowDelete: Bool
    public let createdAtEpochMs: Int64
    public let scope: String?

    public var resolvedScope: String {
        scope == "shared_storage" ? "shared_storage" : "selected_folder"
    }

    public init(
        grantId: String,
        name: String,
        access: String,
        allowDelete: Bool = false,
        createdAtEpochMs: Int64,
        scope: String? = nil
    ) {
        self.grantId = grantId
        self.name = name
        self.access = access
        self.allowDelete = allowDelete
        self.createdAtEpochMs = createdAtEpochMs
        self.scope = scope
    }
}

public struct RemoteGrantsResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grants: [RemoteGrantDTO]

    public init(v: Int = WiFiProtocol.version, grants: [RemoteGrantDTO]) {
        self.v = v
        self.grants = grants
    }
}

public struct RemoteEntryDTO: Codable, Equatable, Sendable {
    public let name: String
    public let kind: String
    public let sizeBytes: Int64
    public let modifiedAtEpochMs: Int64
    public let mimeType: String?
    public let canRead: Bool
    public let canWrite: Bool
    public let canDelete: Bool
    public let hasThumbnail: Bool

    public init(
        name: String,
        kind: String,
        sizeBytes: Int64,
        modifiedAtEpochMs: Int64,
        mimeType: String? = nil,
        canRead: Bool = true,
        canWrite: Bool = false,
        canDelete: Bool = false,
        hasThumbnail: Bool = false
    ) {
        self.name = name
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.modifiedAtEpochMs = modifiedAtEpochMs
        self.mimeType = mimeType
        self.canRead = canRead
        self.canWrite = canWrite
        self.canDelete = canDelete
        self.hasThumbnail = hasThumbnail
    }
}

public struct RemoteListResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grantId: String
    public let path: [String]
    public let entries: [RemoteEntryDTO]
    public let nextCursor: String?
    public let truncated: Bool

    public init(
        v: Int = WiFiProtocol.version,
        grantId: String,
        path: [String],
        entries: [RemoteEntryDTO],
        nextCursor: String? = nil,
        truncated: Bool = false
    ) {
        self.v = v
        self.grantId = grantId
        self.path = path
        self.entries = entries
        self.nextCursor = nextCursor
        self.truncated = truncated
    }
}

public struct RemoteStatResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grantId: String
    public let path: [String]
    public let entry: RemoteEntryDTO

    public init(v: Int = WiFiProtocol.version, grantId: String, path: [String], entry: RemoteEntryDTO) {
        self.v = v
        self.grantId = grantId
        self.path = path
        self.entry = entry
    }
}

public struct RemoteMkdirRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grantId: String
    public let path: [String]
    public let idempotencyKey: String?

    public init(v: Int = WiFiProtocol.version, grantId: String, path: [String], idempotencyKey: String? = nil) {
        self.v = v
        self.grantId = grantId
        self.path = path
        self.idempotencyKey = idempotencyKey
    }
}

public struct RemoteMkdirResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grantId: String
    public let path: [String]
    public let created: Bool

    public init(v: Int = WiFiProtocol.version, grantId: String, path: [String], created: Bool = true) {
        self.v = v
        self.grantId = grantId
        self.path = path
        self.created = created
    }
}

public struct RemoteRenameRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grantId: String
    public let path: [String]
    public let newName: String
    public let expectedModifiedAtEpochMs: Int64?
    public let idempotencyKey: String?

    public init(
        v: Int = WiFiProtocol.version,
        grantId: String,
        path: [String],
        newName: String,
        expectedModifiedAtEpochMs: Int64? = nil,
        idempotencyKey: String? = nil
    ) {
        self.v = v
        self.grantId = grantId
        self.path = path
        self.newName = newName
        self.expectedModifiedAtEpochMs = expectedModifiedAtEpochMs
        self.idempotencyKey = idempotencyKey
    }
}

public struct RemoteDeleteRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grantId: String
    public let path: [String]
    public let expectedModifiedAtEpochMs: Int64?
    public let idempotencyKey: String?

    public init(
        v: Int = WiFiProtocol.version,
        grantId: String,
        path: [String],
        expectedModifiedAtEpochMs: Int64? = nil,
        idempotencyKey: String? = nil
    ) {
        self.v = v
        self.grantId = grantId
        self.path = path
        self.expectedModifiedAtEpochMs = expectedModifiedAtEpochMs
        self.idempotencyKey = idempotencyKey
    }
}

public struct RemoteMutationResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grantId: String
    public let path: [String]
    public let ok: Bool
    public let newName: String?

    public init(
        v: Int = WiFiProtocol.version,
        grantId: String,
        path: [String],
        ok: Bool = true,
        newName: String? = nil
    ) {
        self.v = v
        self.grantId = grantId
        self.path = path
        self.ok = ok
        self.newName = newName
    }
}

public struct AndroidGrantsSyncRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let grants: [RemoteGrantDTO]

    public init(v: Int = WiFiProtocol.version, grants: [RemoteGrantDTO]) {
        self.v = v
        self.grants = grants
    }
}

public enum AndroidRemoteOp: String, Codable, Equatable, Sendable {
    case list
    case stat
    case thumbnail
    case download
    case upload
    case mkdir
    case rename
    case delete
}

public struct AndroidRemoteCommandDTO: Codable, Equatable, Sendable {
    public let requestId: String
    public let op: String
    public let grantId: String
    public let path: [String]
    public let query: String?
    public let cursor: String?
    public let limit: Int?
    public let maxSize: Int?
    public let overwrite: String?
    public let newName: String?
    public let expectedModifiedAtEpochMs: Int64?
    public let idempotencyKey: String?
    public let expiresAtEpochMs: Int64?
    public let expectedSizeBytes: Int64?
    public let expectedSha256: String?

    public init(
        requestId: String,
        op: String,
        grantId: String,
        path: [String] = [],
        query: String? = nil,
        cursor: String? = nil,
        limit: Int? = nil,
        maxSize: Int? = nil,
        overwrite: String? = nil,
        newName: String? = nil,
        expectedModifiedAtEpochMs: Int64? = nil,
        idempotencyKey: String? = nil,
        expiresAtEpochMs: Int64? = nil,
        expectedSizeBytes: Int64? = nil,
        expectedSha256: String? = nil
    ) {
        self.requestId = requestId
        self.op = op
        self.grantId = grantId
        self.path = path
        self.query = query
        self.cursor = cursor
        self.limit = limit
        self.maxSize = maxSize
        self.overwrite = overwrite
        self.newName = newName
        self.expectedModifiedAtEpochMs = expectedModifiedAtEpochMs
        self.idempotencyKey = idempotencyKey
        self.expiresAtEpochMs = expiresAtEpochMs
        self.expectedSizeBytes = expectedSizeBytes
        self.expectedSha256 = expectedSha256
    }
}

public struct AndroidRemoteRequestsResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let requests: [AndroidRemoteCommandDTO]

    public init(v: Int = WiFiProtocol.version, requests: [AndroidRemoteCommandDTO]) {
        self.v = v
        self.requests = requests
    }
}

public struct AndroidRemoteCommandResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let requestId: String
    public let ok: Bool
    public let errorCode: String?
    public let errorMessage: String?
    public let grants: [RemoteGrantDTO]?
    public let entries: [RemoteEntryDTO]?
    public let nextCursor: String?
    public let truncated: Bool?
    public let entry: RemoteEntryDTO?
    public let created: BooleanLiteralType?

    public init(
        v: Int = WiFiProtocol.version,
        requestId: String,
        ok: Bool,
        errorCode: String? = nil,
        errorMessage: String? = nil,
        grants: [RemoteGrantDTO]? = nil,
        entries: [RemoteEntryDTO]? = nil,
        nextCursor: String? = nil,
        truncated: Bool? = nil,
        entry: RemoteEntryDTO? = nil,
        created: Bool? = nil
    ) {
        self.v = v
        self.requestId = requestId
        self.ok = ok
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.grants = grants
        self.entries = entries
        self.nextCursor = nextCursor
        self.truncated = truncated
        self.entry = entry
        self.created = created
    }
}
