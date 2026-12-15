import Foundation
import Security

public struct PairedDeviceRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID { pairId }
    public let pairId: UUID
    public let phoneId: UUID
    public var name: String
    public var credentialSHA256Hex: String
    public var permissions: [String]
    public let pairedAt: Date
    public var lastSeenAt: Date

    public init(
        pairId: UUID,
        phoneId: UUID,
        name: String,
        credentialSHA256Hex: String,
        permissions: [String] = ["transfer"],
        pairedAt: Date = Date(),
        lastSeenAt: Date = Date()
    ) {
        self.pairId = pairId
        self.phoneId = phoneId
        self.name = name
        self.credentialSHA256Hex = credentialSHA256Hex
        self.permissions = permissions
        self.pairedAt = pairedAt
        self.lastSeenAt = lastSeenAt
    }

    public var summary: TrustedDeviceSummary {
        TrustedDeviceSummary(
            pairId: pairId,
            phoneId: phoneId,
            name: name,
            pairedAt: pairedAt,
            lastSeenAt: lastSeenAt
        )
    }
}

public struct TrustedDeviceSummary: Equatable, Sendable, Identifiable {
    public var id: UUID { pairId }
    public let pairId: UUID
    public let phoneId: UUID
    public let name: String
    public let pairedAt: Date
    public let lastSeenAt: Date
}

public protocol TrustPersistenceBackend: Sendable {
    func loadRawData() throws -> Data?
    func saveRawData(_ data: Data) throws
    func deleteAllRawData() throws
}

/// Stores hashed pair trust records inside macOS Keychain (`kSecClassGenericPassword`).
public final class KeychainTrustPersistenceBackend: TrustPersistenceBackend, @unchecked Sendable {
    private let service: String
    private let account: String

    public init(
        service: String = "com.droidbridge.macos.wifi.v1.trust",
        account: String = "paired-devices"
    ) {
        self.service = service
        self.account = account
    }

    public func loadRawData() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var ref: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &ref)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw WiFiCryptoError.keychainFailure(status, "load trusted devices")
        }
        return ref as? Data
    }

    public func saveRawData(_ data: Data) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrsToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attrsToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw WiFiCryptoError.keychainFailure(addStatus, "save trusted devices")
            }
            return
        }
        throw WiFiCryptoError.keychainFailure(updateStatus, "update trusted devices")
    }

    public func deleteAllRawData() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw WiFiCryptoError.keychainFailure(status, "delete trusted devices")
        }
    }
}

public final class InMemoryTrustPersistenceBackend: TrustPersistenceBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Data?

    public init() {}

    public func loadRawData() throws -> Data? {
        lock.withLock { storage }
    }

    public func saveRawData(_ data: Data) throws {
        lock.withLock { storage = data }
    }

    public func deleteAllRawData() throws {
        lock.withLock { storage = nil }
    }
}

/// Manages paired phone trust records and constant-time SHA-256 bearer authentication.
public final class TrustedDeviceStore: @unchecked Sendable {
    private let backend: TrustPersistenceBackend
    private let mirrorFileURL: URL?
    private let lock = NSLock()
    private var cachedRecords: [PairedDeviceRecord]

    public static func defaultMirrorURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("DroidBridge", isDirectory: true)
            .appendingPathComponent("trusted-devices.json", isDirectory: false)
    }

    public init(
        backend: TrustPersistenceBackend = KeychainTrustPersistenceBackend(),
        mirrorFileURL: URL? = nil
    ) {
        self.backend = backend
        if let mirrorFileURL {
            self.mirrorFileURL = mirrorFileURL
        } else if backend is KeychainTrustPersistenceBackend {
            self.mirrorFileURL = Self.defaultMirrorURL()
        } else {
            self.mirrorFileURL = nil
        }

        do {
            if let raw = try backend.loadRawData(),
               let decoded = try? JSONDecoder().decode([PairedDeviceRecord].self, from: raw) {
                self.cachedRecords = decoded
                if let url = self.mirrorFileURL {
                    try? Self.writeMirror(raw, to: url)
                }
            } else {
                self.cachedRecords = []
            }
        } catch {
            // Keychain ACL errors on rebuilt ad-hoc binaries must not wipe hashed trust records.
            if let url = self.mirrorFileURL,
               let fallbackRaw = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode([PairedDeviceRecord].self, from: fallbackRaw) {
                self.cachedRecords = decoded
            } else {
                self.cachedRecords = []
            }
        }
    }

    public func listTrustedDevices() -> [TrustedDeviceSummary] {
        lock.withLock {
            cachedRecords
                .sorted(by: { $0.lastSeenAt > $1.lastSeenAt })
                .map(\.summary)
        }
    }

    public func registerPairedDevice(
        phoneId: UUID,
        name: String,
        rawBearerToken: String,
        now: Date = Date()
    ) throws -> TrustedDeviceSummary {
        let tokenDigest = Data(rawBearerToken.utf8).sha256LowercaseHex()
        return try lock.withLock {
            // Rotate any prior pairing for the same phoneId cleanly.
            cachedRecords.removeAll { $0.phoneId == phoneId }
            let record = PairedDeviceRecord(
                pairId: UUID(),
                phoneId: phoneId,
                name: name,
                credentialSHA256Hex: tokenDigest,
                permissions: ["transfer"],
                pairedAt: now,
                lastSeenAt: now
            )
            cachedRecords.append(record)
            try persistLocked()
            return record.summary
        }
    }

    public func authenticate(bearerToken: String, now: Date = Date()) -> TrustedDeviceSummary? {
        guard ProtocolValidation.isValidBearerOrInviteToken(bearerToken) else {
            return nil
        }
        let presentedDigest = Data(bearerToken.utf8).sha256LowercaseHex()
        return lock.withLock {
            var matchedIndex: Int?
            for idx in cachedRecords.indices {
                if ConstantTime.equals(cachedRecords[idx].credentialSHA256Hex, presentedDigest) {
                    matchedIndex = idx
                }
            }
            guard let idx = matchedIndex else { return nil }
            cachedRecords[idx].lastSeenAt = now
            // Avoid redundant Keychain writes on every trusted reconnect/info poll.
            return cachedRecords[idx].summary
        }
    }

    @discardableResult
    public func revoke(pairId: UUID) throws -> Bool {
        try lock.withLock {
            let before = cachedRecords.count
            cachedRecords.removeAll { $0.pairId == pairId }
            guard cachedRecords.count != before else { return false }
            try persistLocked()
            return true
        }
    }

    public func revokeAll() throws {
        try lock.withLock {
            cachedRecords.removeAll()
            try backend.deleteAllRawData()
            if let mirrorFileURL {
                try? FileManager.default.removeItem(at: mirrorFileURL)
            }
        }
    }

    private func persistLocked() throws {
        let data = try JSONEncoder().encode(cachedRecords)
        if let mirrorFileURL {
            try? Self.writeMirror(data, to: mirrorFileURL)
        }
        try backend.saveRawData(data)
    }

    private static func writeMirror(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
