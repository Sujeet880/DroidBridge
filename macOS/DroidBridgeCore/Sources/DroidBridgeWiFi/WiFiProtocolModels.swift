import CryptoKit
import Foundation

public enum WiFiProtocol {
    public static let version = 1
    public static let serviceType = "_droidbridge._tcp"
    public static let serviceDomain = "local."
    public static let maxJSONBodyBytes = 256 * 1024
    public static let inviteTTLSeconds: TimeInterval = 120
    public static let approvalTimeoutSeconds: TimeInterval = 60
    public static let tokenByteCount = 32
    public static let maxFilesPerBatch = 1000
    public static let maxRelativeDepth = 32
    public static let idleBatchTimeoutSeconds: TimeInterval = 600
    public static let streamIdleTimeoutSeconds: TimeInterval = 60
    public static let maxConcurrentBatchesPerPair = 2
    public static let maxConcurrentBatchesPerMac = 4
    public static let streamChunkSizeBytes = 128 * 1024
}

public enum WiFiErrorCode: String, Codable, Sendable, Equatable, Error {
    case invalidRequest = "INVALID_REQUEST"
    case unauthorized = "UNAUTHORIZED"
    case denied = "DENIED"
    case notFound = "NOT_FOUND"
    case invalidState = "INVALID_STATE"
    case conflict = "CONFLICT"
    case expired = "EXPIRED"
    case limitExceeded = "LIMIT_EXCEEDED"
    case unsupportedMedia = "UNSUPPORTED_MEDIA"
    case integrityMismatch = "INTEGRITY_MISMATCH"
    case versionUnsupported = "VERSION_UNSUPPORTED"
    case rateLimited = "RATE_LIMITED"
    case `internal` = "INTERNAL"
    case unavailable = "UNAVAILABLE"
    case insufficientStorage = "INSUFFICIENT_STORAGE"

    public var defaultHTTPStatus: Int {
        switch self {
        case .invalidRequest: return 400
        case .unauthorized: return 401
        case .denied: return 403
        case .notFound: return 404
        case .invalidState, .conflict: return 409
        case .expired: return 410
        case .limitExceeded: return 413
        case .unsupportedMedia: return 415
        case .integrityMismatch: return 422
        case .versionUnsupported: return 426
        case .rateLimited: return 429
        case .internal: return 500
        case .unavailable: return 503
        case .insufficientStorage: return 507
        }
    }
}

public struct WiFiErrorBodyDTO: Codable, Equatable, Sendable {
    public let code: WiFiErrorCode
    public let message: String

    public init(code: WiFiErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

public struct WiFiErrorResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let error: WiFiErrorBodyDTO

    public init(v: Int = WiFiProtocol.version, code: WiFiErrorCode, message: String) {
        self.v = v
        self.error = WiFiErrorBodyDTO(code: code, message: message)
    }
}

public struct PairingQRPayload: Codable, Equatable, Sendable {
    public let v: Int
    public let macId: String
    public let name: String
    public let host: String
    public let port: Int
    public let spki: String
    public let invite: String

    public init(
        v: Int = WiFiProtocol.version,
        macId: String,
        name: String,
        host: String,
        port: Int,
        spki: String,
        invite: String
    ) {
        self.v = v
        self.macId = macId
        self.name = name
        self.host = host
        self.port = port
        self.spki = spki
        self.invite = invite
    }

    public func encodedJSONString() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}

public struct PairRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let invite: String
    public let phoneId: String
    public let name: String
}

public struct PairResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let macId: String
    public let phoneId: String
    public let pairId: String
    public let token: String

    public init(v: Int = WiFiProtocol.version, macId: String, phoneId: String, pairId: String, token: String) {
        self.v = v
        self.macId = macId
        self.phoneId = phoneId
        self.pairId = pairId
        self.token = token
    }
}

public struct AuthenticatedInfoDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let macId: String
    public let name: String
    public let pairId: String
    public let capabilities: [String]

    public init(
        v: Int = WiFiProtocol.version,
        macId: String,
        name: String,
        pairId: String,
        capabilities: [String] = ["transfer_v1", "remote_fs_v1", "text_bridge_v1", "background_v1"]
    ) {
        self.v = v
        self.macId = macId
        self.name = name
        self.pairId = pairId
        self.capabilities = capabilities
    }
}

public struct RevokePairingResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let pairId: String
    public let revoked: Bool

    public init(v: Int = WiFiProtocol.version, pairId: String, revoked: Bool = true) {
        self.v = v
        self.pairId = pairId
        self.revoked = revoked
    }
}

public enum WiFiTransferDirection: String, Codable, Equatable, Sendable {
    case phoneToMac = "phone_to_mac"
    case macToPhone = "mac_to_phone"
}

public enum WiFiTransferState: String, Codable, Equatable, Sendable {
    case pending
    case accepted
    case transferring
    case completed
    case rejected
    case cancelled
    case failed
    case expired

    public var isTerminal: Bool {
        switch self {
        case .completed, .rejected, .cancelled, .failed, .expired:
            return true
        case .pending, .accepted, .transferring:
            return false
        }
    }

    public var isActiveForConcurrencyLimit: Bool {
        switch self {
        case .pending, .accepted, .transferring:
            return true
        case .completed, .rejected, .cancelled, .failed, .expired:
            return false
        }
    }
}

public struct WiFiManifestFileDTO: Codable, Equatable, Sendable {
    public let fileId: String
    public let path: [String]
    public let sizeBytes: Int64
    public let sha256: String

    public init(fileId: String, path: [String], sizeBytes: Int64, sha256: String) {
        self.fileId = fileId
        self.path = path
        self.sizeBytes = sizeBytes
        self.sha256 = sha256
    }
}

public struct WiFiTransferManifestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let transferId: String
    public let direction: WiFiTransferDirection
    public let files: [WiFiManifestFileDTO]

    public init(
        v: Int = WiFiProtocol.version,
        transferId: String,
        direction: WiFiTransferDirection,
        files: [WiFiManifestFileDTO]
    ) {
        self.v = v
        self.transferId = transferId
        self.direction = direction
        self.files = files
    }
}

public struct WiFiTransferStateResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let transferId: String
    public let state: WiFiTransferState

    public init(v: Int = WiFiProtocol.version, transferId: String, state: WiFiTransferState) {
        self.v = v
        self.transferId = transferId
        self.state = state
    }
}

public struct WiFiTransferStatusDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let manifest: WiFiTransferManifestDTO
    public let state: WiFiTransferState
    public let verifiedFileIds: [String]

    public init(
        v: Int = WiFiProtocol.version,
        manifest: WiFiTransferManifestDTO,
        state: WiFiTransferState,
        verifiedFileIds: [String]
    ) {
        self.v = v
        self.manifest = manifest
        self.state = state
        self.verifiedFileIds = verifiedFileIds
    }
}

public struct WiFiOffersResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let offers: [WiFiTransferStatusDTO]

    public init(v: Int = WiFiProtocol.version, offers: [WiFiTransferStatusDTO]) {
        self.v = v
        self.offers = offers
    }
}

public struct WiFiTransferDecisionRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let accept: Bool

    public init(v: Int = WiFiProtocol.version, accept: Bool) {
        self.v = v
        self.accept = accept
    }
}

public struct WiFiFileVerifiedResponseDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let fileId: String
    public let verified: Bool

    public init(v: Int = WiFiProtocol.version, fileId: String, verified: Bool) {
        self.v = v
        self.fileId = fileId
        self.verified = verified
    }
}

public struct WiFiDownloadReceiptRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let sizeBytes: Int64
    public let sha256: String

    public init(v: Int = WiFiProtocol.version, sizeBytes: Int64, sha256: String) {
        self.v = v
        self.sizeBytes = sizeBytes
        self.sha256 = sha256
    }
}

public struct WiFiTransferFailRequestDTO: Codable, Equatable, Sendable {
    public let v: Int
    public let code: String?
    public let message: String?

    public init(v: Int = WiFiProtocol.version, code: String? = nil, message: String? = nil) {
        self.v = v
        self.code = code
        self.message = message
    }
}

// MARK: - Strict Validation & Codec

public enum StrictJSONValidationError: Error, Equatable, Sendable {
    case payloadTooLarge
    case malformedJSON
    case duplicateKey(String)
    case unsupportedVersion(Int)
    case missingVersion
    case invalidField(String)
}

public enum StrictJSONCodec {
    public static func decodeValidated<T: Decodable>(
        _ type: T.Type,
        from data: Data,
        maxBytes: Int = WiFiProtocol.maxJSONBodyBytes
    ) throws -> T {
        guard data.count <= maxBytes else {
            throw StrictJSONValidationError.payloadTooLarge
        }
        guard !data.isEmpty else {
            throw StrictJSONValidationError.malformedJSON
        }
        try rejectDuplicateKeysAndInvalidPrimitives(in: data)

        let rawObj: Any
        do {
            rawObj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw StrictJSONValidationError.malformedJSON
        }
        guard let dict = rawObj as? [String: Any] else {
            throw StrictJSONValidationError.invalidField("root must be a JSON object")
        }

        // Verify strict integer "v" before Decodable so "1.0" is never silently coerced to 1.
        guard let versionNumber = dict["v"] else {
            throw StrictJSONValidationError.missingVersion
        }
        guard let intVersion = strictInt(versionNumber) else {
            throw StrictJSONValidationError.invalidField("v must be an integer")
        }
        guard intVersion == WiFiProtocol.version else {
            throw StrictJSONValidationError.unsupportedVersion(intVersion)
        }

        // Ensure any sizeBytes or port fields in JSON are strict integers, never booleans or floats.
        try validateIntegerFieldsRecursively(in: dict)

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw StrictJSONValidationError.invalidField("schema mismatch")
        }
    }

    public static func strictInt(_ value: Any) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        if CFNumberIsFloatType(number) { return nil }
        return number.intValue
    }

    public static func strictInt64(_ value: Any) -> Int64? {
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        if CFNumberIsFloatType(number) { return nil }
        return number.int64Value
    }

    public static func rejectDuplicateKeysAndInvalidPrimitives(in data: Data) throws {
        let bytes = Array(data)
        let n = bytes.count
        var idx = 0

        enum Container {
            case object(expectingKeyOrEnd: Bool, seenKeys: Set<String>)
            case array(expectingValueOrEnd: Bool)
        }
        var stack: [Container] = []

        func skipWhitespace() {
            while idx < n {
                let b = bytes[idx]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                    idx += 1
                } else {
                    break
                }
            }
        }

        func parseString() throws -> String {
            guard idx < n, bytes[idx] == 0x22 else {
                throw StrictJSONValidationError.malformedJSON
            }
            idx += 1
            var utf8: [UInt8] = []
            while idx < n {
                let b = bytes[idx]
                if b == 0x22 {
                    idx += 1
                    guard let s = String(bytes: utf8, encoding: .utf8) else {
                        throw StrictJSONValidationError.malformedJSON
                    }
                    return s
                }
                if b == 0x5C {
                    idx += 1
                    guard idx < n else { throw StrictJSONValidationError.malformedJSON }
                    let esc = bytes[idx]
                    idx += 1
                    switch esc {
                    case 0x22: utf8.append(0x22)
                    case 0x5C: utf8.append(0x5C)
                    case 0x2F: utf8.append(0x2F)
                    case 0x62: utf8.append(0x08)
                    case 0x66: utf8.append(0x0C)
                    case 0x6E: utf8.append(0x0A)
                    case 0x72: utf8.append(0x0D)
                    case 0x74: utf8.append(0x09)
                    case 0x75:
                        guard idx + 4 <= n else { throw StrictJSONValidationError.malformedJSON }
                        let hexSlice = bytes[idx..<(idx + 4)]
                        idx += 4
                        guard let hexStr = String(bytes: hexSlice, encoding: .ascii),
                              let codeUnit = UInt16(hexStr, radix: 16) else {
                            throw StrictJSONValidationError.malformedJSON
                        }
                        if (0xD800...0xDBFF).contains(codeUnit) {
                            // Surrogate pair if followed by \uXXXX
                            if idx + 6 <= n && bytes[idx] == 0x5C && bytes[idx + 1] == 0x75,
                               let lowStr = String(bytes: bytes[(idx + 2)..<(idx + 6)], encoding: .ascii),
                               let low = UInt16(lowStr, radix: 16),
                               (0xDC00...0xDFFF).contains(low) {
                                idx += 6
                                let scalar = 0x10000 + ((UInt32(codeUnit - 0xD800) << 10) | UInt32(low - 0xDC00))
                                if let u = UnicodeScalar(scalar) {
                                    utf8.append(contentsOf: String(u).utf8)
                                }
                            } else {
                                throw StrictJSONValidationError.malformedJSON
                            }
                        } else if let scalar = UnicodeScalar(codeUnit) {
                            utf8.append(contentsOf: String(scalar).utf8)
                        } else {
                            throw StrictJSONValidationError.malformedJSON
                        }
                    default:
                        throw StrictJSONValidationError.malformedJSON
                    }
                } else {
                    utf8.append(b)
                    idx += 1
                }
            }
            throw StrictJSONValidationError.malformedJSON
        }

        // Tokenize strings and structural tokens to check duplicate keys in any object.
        while idx < n {
            skipWhitespace()
            guard idx < n else { break }
            let b = bytes[idx]
            switch b {
            case 0x7B: // '{'
                idx += 1
                stack.append(.object(expectingKeyOrEnd: true, seenKeys: []))
            case 0x7D: // '}'
                idx += 1
                guard let last = stack.popLast(), case .object = last else {
                    throw StrictJSONValidationError.malformedJSON
                }
                if case .object(_, let seen) = stack.last {
                    stack[stack.count - 1] = .object(expectingKeyOrEnd: false, seenKeys: seen)
                }
            case 0x5B: // '['
                idx += 1
                stack.append(.array(expectingValueOrEnd: true))
            case 0x5D: // ']'
                idx += 1
                guard let last = stack.popLast(), case .array = last else {
                    throw StrictJSONValidationError.malformedJSON
                }
            case 0x2C: // ','
                idx += 1
                if let top = stack.last {
                    switch top {
                    case .object(_, let seen):
                        stack[stack.count - 1] = .object(expectingKeyOrEnd: true, seenKeys: seen)
                    case .array:
                        stack[stack.count - 1] = .array(expectingValueOrEnd: true)
                    }
                }
            case 0x3A: // ':'
                idx += 1
                if case .object(_, let seen) = stack.last {
                    stack[stack.count - 1] = .object(expectingKeyOrEnd: false, seenKeys: seen)
                }
            case 0x22: // '"'
                let str = try parseString()
                if case .object(let expectingKey, var seen) = stack.last, expectingKey {
                    if !seen.insert(str).inserted {
                        throw StrictJSONValidationError.duplicateKey(str)
                    }
                    stack[stack.count - 1] = .object(expectingKeyOrEnd: false, seenKeys: seen)
                }
            default:
                idx += 1
            }
        }
    }

    private static func validateIntegerFieldsRecursively(in value: Any) throws {
        if let dict = value as? [String: Any] {
            for (k, v) in dict {
                if k == "sizeBytes" || k == "port" || k == "v" {
                    guard strictInt64(v) != nil else {
                        throw StrictJSONValidationError.invalidField("\(k) must be an integer")
                    }
                }
                try validateIntegerFieldsRecursively(in: v)
            }
        } else if let arr = value as? [Any] {
            for item in arr {
                try validateIntegerFieldsRecursively(in: item)
            }
        }
    }
}

public enum ProtocolValidation {
    public static func isValidUUID(_ string: String) -> Bool {
        guard string.count == 36, UUID(uuidString: string) != nil else { return false }
        return true
    }

    public static func isValidHexSHA256(_ string: String) -> Bool {
        guard string.count == 64 else { return false }
        return string.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39) ||
            (scalar.value >= 0x61 && scalar.value <= 0x66)
        }
    }

    public static func isValidBearerOrInviteToken(_ string: String) -> Bool {
        guard let decoded = Data(base64URLUnpadded: string) else { return false }
        return decoded.count == WiFiProtocol.tokenByteCount
    }

    public static func isValidRelativePath(_ components: [String]) -> Bool {
        guard !components.isEmpty, components.count <= WiFiProtocol.maxRelativeDepth else {
            return false
        }
        for segment in components {
            if segment.isEmpty || segment == "." || segment == ".." {
                return false
            }
            if segment.contains("/") || segment.contains("\\") || segment.contains("\0") {
                return false
            }
            if segment.hasPrefix("/") {
                return false
            }
        }
        return true
    }

    public static func validateManifest(_ manifest: WiFiTransferManifestDTO) -> Bool {
        guard manifest.v == WiFiProtocol.version,
              isValidUUID(manifest.transferId),
              !manifest.files.isEmpty,
              manifest.files.count <= WiFiProtocol.maxFilesPerBatch else {
            return false
        }
        var seenFileIDs = Set<String>()
        var seenPaths = Set<String>()
        for file in manifest.files {
            if !isValidUUID(file.fileId) ||
                file.sizeBytes < 0 ||
                !isValidHexSHA256(file.sha256) ||
                !isValidRelativePath(file.path) {
                return false
            }
            let normalizedID = file.fileId.lowercased()
            let normalizedPath = file.path.map { $0.lowercased() }.joined(separator: "/")
            if !seenFileIDs.insert(normalizedID).inserted || !seenPaths.insert(normalizedPath).inserted {
                return false
            }
        }
        return true
    }

    public static func uniqueFilename(desiredName: String, existingNames: Set<String>) -> String {
        let lowerExisting = Set(existingNames.map { $0.lowercased() })
        if !lowerExisting.contains(desiredName.lowercased()) {
            return desiredName
        }

        let base: String
        let ext: String
        if let dotIndex = desiredName.lastIndex(of: "."), dotIndex > desiredName.startIndex {
            let suffix = String(desiredName[dotIndex...])
            if suffix.count > 1 {
                base = String(desiredName[..<dotIndex])
                ext = suffix
            } else {
                base = desiredName
                ext = ""
            }
        } else {
            base = desiredName
            ext = ""
        }

        var counter = 1
        while true {
            let candidate = "\(base) (\(counter))\(ext)"
            if !lowerExisting.contains(candidate.lowercased()) {
                return candidate
            }
            counter += 1
        }
    }
}

public extension Data {
    func base64URLEncodedUnpadded() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLUnpadded string: String) {
        guard !string.isEmpty,
              !string.contains("+"),
              !string.contains("/"),
              !string.contains("=") else {
            return nil
        }
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = base64.count % 4
        if rem == 1 { return nil }
        if rem > 0 {
            base64.append(String(repeating: "=", count: 4 - rem))
        }
        guard let data = Data(base64Encoded: base64),
              data.base64URLEncodedUnpadded() == string else {
            return nil
        }
        self = data
    }

    func sha256LowercaseHex() -> String {
        SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined()
    }
}

public enum ConstantTime {
    public static func equals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= (a ^ b)
        }
        return diff == 0
    }

    public static func equals(_ lhs: String, _ rhs: String) -> Bool {
        equals(Data(lhs.utf8), Data(rhs.utf8))
    }
}
