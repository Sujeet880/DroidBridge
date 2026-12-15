import CryptoKit
import Foundation
@preconcurrency import Security
import SwiftASN1
import X509

public enum WiFiCryptoError: Error, CustomStringConvertible, Sendable {
    case keychainFailure(OSStatus, String)
    case randomGenerationFailed(OSStatus)
    case certificateGenerationFailed(String)
    case identityCreationFailed(OSStatus)
    case signingFailed(String)

    public var description: String {
        switch self {
        case .keychainFailure(let status, let context):
            return "Keychain error (\(status)) during \(context)"
        case .randomGenerationFailed(let status):
            return "CSPRNG failure (\(status))"
        case .certificateGenerationFailed(let detail):
            return "Certificate generation failed: \(detail)"
        case .identityCreationFailed(let status):
            return "SecIdentity creation failed (\(status))"
        case .signingFailed(let detail):
            return "Signature operation failed: \(detail)"
        }
    }
}

public enum SecureTokenGenerator {
    public static func randomToken(byteCount: Int = WiFiProtocol.tokenByteCount) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        guard status == errSecSuccess else {
            throw WiFiCryptoError.randomGenerationFailed(status)
        }
        return Data(bytes).base64URLEncodedUnpadded()
    }
}

public struct WiFiDeviceIdentity: @unchecked Sendable {
    public let macId: UUID
    public let spkiSHA256Hex: String
    public let certificateDER: Data
    public let secIdentity: SecIdentity

    public init(macId: UUID, spkiSHA256Hex: String, certificateDER: Data, secIdentity: SecIdentity) {
        self.macId = macId
        self.spkiSHA256Hex = spkiSHA256Hex
        self.certificateDER = certificateDER
        self.secIdentity = secIdentity
    }
}

public protocol WiFiIdentityStoring: Sendable {
    func loadOrCreateIdentity(displayName: String) throws -> WiFiDeviceIdentity
    func renewCertificatePreservingKey(displayName: String) throws -> WiFiDeviceIdentity
}

/// Manages persistent UUIDv4 `macId` and Keychain-backed ECDSA P-256 identity & leaf certificate.
public final class KeychainWiFiIdentityStore: WiFiIdentityStoring, @unchecked Sendable {
    private let serviceNamespace: String
    private let publicMetadataURL: URL?
    private static let keychainLock = NSLock()

    private var macIdAccount: String { "installation-uuid" }
    private var certDERAccount: String { "tls-leaf-cert-der" }
    private var keyTagData: Data { Data("\(serviceNamespace).tls-ec-p256".utf8) }
    private var certLabel: String { "\(serviceNamespace) TLS Leaf Certificate" }

    private struct PublicIdentityMetadata: Codable {
        let macId: String
        let certificateDER: Data
    }

    public init(
        serviceNamespace: String = "com.droidbridge.macos.wifi.v1",
        publicMetadataURL: URL? = nil
    ) {
        self.serviceNamespace = serviceNamespace
        if let publicMetadataURL {
            self.publicMetadataURL = publicMetadataURL
        } else if serviceNamespace == "com.droidbridge.macos.wifi.v1" {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.publicMetadataURL = appSupport
                .appendingPathComponent("DroidBridge", isDirectory: true)
                .appendingPathComponent("wifi_public_identity.json")
        } else {
            self.publicMetadataURL = nil
        }
    }

    public func loadOrCreateIdentity(displayName: String) throws -> WiFiDeviceIdentity {
        try Self.keychainLock.withLock {
            try buildOrLoadIdentityLocked(displayName: displayName, forceRenewCertificate: false)
        }
    }

    public func renewCertificatePreservingKey(displayName: String) throws -> WiFiDeviceIdentity {
        try Self.keychainLock.withLock {
            try buildOrLoadIdentityLocked(displayName: displayName, forceRenewCertificate: true)
        }
    }

    /// Removes scoped Keychain test items cleanly (for isolated Keychain verification tests).
    public func deleteScopedItems() {
        Self.keychainLock.withLock {
            let macIdDel: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: serviceNamespace,
                kSecAttrAccount as String: macIdAccount
            ]
            SecItemDelete(macIdDel as CFDictionary)

            let keyDel: [String: Any] = [
                kSecClass as String: kSecClassKey,
                kSecAttrApplicationTag as String: keyTagData
            ]
            SecItemDelete(keyDel as CFDictionary)

            let certDel: [String: Any] = [
                kSecClass as String: kSecClassCertificate,
                kSecAttrLabel as String: certLabel
            ]
            SecItemDelete(certDel as CFDictionary)

            let certDERDel: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: serviceNamespace,
                kSecAttrAccount as String: certDERAccount
            ]
            SecItemDelete(certDERDel as CFDictionary)

            if let publicMetadataURL {
                try? FileManager.default.removeItem(at: publicMetadataURL)
            }
        }
    }

    private func buildOrLoadIdentityLocked(displayName: String, forceRenewCertificate: Bool) throws -> WiFiDeviceIdentity {
        let macId = try loadOrCreateMacIdLocked()
        let privateKey = try loadOrCreateECDSAKeyLocked()
        let signer = try Certificate.PrivateKey(privateKey)
        let spkiSHA256 = try Self.spkiSHA256Hex(for: signer.publicKey)

        if !forceRenewCertificate,
           let certDER = loadSavedCertDERLocked(),
           let existingCert = SecCertificateCreateWithData(nil, certDER as CFData),
           try isCertificateValidAndMatchesSPKI(certDER: certDER, expectedSPKI: spkiSHA256),
           let identity = createValidatedSecIdentity(for: existingCert, expectedSPKI: spkiSHA256, expectedDER: certDER) {
            savePublicMetadataIfNeeded(macId: macId, certDER: certDER)
            return WiFiDeviceIdentity(
                macId: macId,
                spkiSHA256Hex: spkiSHA256,
                certificateDER: certDER,
                secIdentity: identity
            )
        }

        // Issue leaf certificate while keeping the same permanent Keychain ECDSA P-256 key.
        let certDER = try generateSelfSignedLeafDER(
            macId: macId,
            displayName: displayName,
            signer: signer
        )
        guard let secCert = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw WiFiCryptoError.certificateGenerationFailed("SecCertificateCreateWithData returned nil")
        }

        let addCertQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: secCert
        ]
        let addStatus = SecItemAdd(addCertQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess || addStatus == errSecDuplicateItem else {
            throw WiFiCryptoError.keychainFailure(addStatus, "add TLS leaf certificate")
        }
        try saveCertDERLocked(macId: macId, certDER: certDER)

        guard let identity = createValidatedSecIdentity(for: secCert, expectedSPKI: spkiSHA256, expectedDER: certDER) else {
            throw WiFiCryptoError.identityCreationFailed(errSecItemNotFound)
        }

        return WiFiDeviceIdentity(
            macId: macId,
            spkiSHA256Hex: spkiSHA256,
            certificateDER: certDER,
            secIdentity: identity
        )
    }

    private func loadPublicMetadataLocked() -> PublicIdentityMetadata? {
        guard let publicMetadataURL,
              let data = try? Data(contentsOf: publicMetadataURL),
              let decoded = try? JSONDecoder().decode(PublicIdentityMetadata.self, from: data) else {
            return nil
        }
        return decoded
    }

    private func savePublicMetadataIfNeeded(macId: UUID, certDER: Data) {
        guard let publicMetadataURL else { return }
        if let existing = loadPublicMetadataLocked(),
           existing.macId.caseInsensitiveCompare(macId.uuidString) == .orderedSame,
           existing.certificateDER == certDER {
            return
        }
        let dir = publicMetadataURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let meta = PublicIdentityMetadata(macId: macId.uuidString.lowercased(), certificateDER: certDER)
        if let encoded = try? JSONEncoder().encode(meta) {
            try? encoded.write(to: publicMetadataURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: publicMetadataURL.path)
        }
    }

    private func loadOrCreateMacIdLocked() throws -> UUID {
        if let meta = loadPublicMetadataLocked(),
           let uuid = UUID(uuidString: meta.macId) {
            return uuid
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceNamespace,
            kSecAttrAccount as String: macIdAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess,
           let data = item as? Data,
           let str = String(data: data, encoding: .utf8),
           let uuid = UUID(uuidString: str) {
            return uuid
        }

        let created = UUID()
        if publicMetadataURL == nil {
            let encoded = Data(created.uuidString.lowercased().utf8)
            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: serviceNamespace,
                kSecAttrAccount as String: macIdAccount,
                kSecValueData as String: encoded,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            SecItemDelete([
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: serviceNamespace,
                kSecAttrAccount as String: macIdAccount
            ] as CFDictionary)
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw WiFiCryptoError.keychainFailure(addStatus, "store installation UUID")
            }
        }
        return created
    }

    private func loadOrCreateECDSAKeyLocked() throws -> SecKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: keyTagData,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecReturnRef as String: true
        ]
        var ref: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &ref)
        if status == errSecSuccess, let key = ref {
            return (key as! SecKey)
        }

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: keyTagData,
                kSecAttrLabel as String: "\(serviceNamespace) TLS Key",
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
        ]
        var err: Unmanaged<CFError>?
        guard let created = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else {
            let nsErr = err?.takeRetainedValue() as Error? as NSError?
            throw WiFiCryptoError.keychainFailure(OSStatus(nsErr?.code ?? -1), "create permanent P-256 key")
        }
        return created
    }

    private func loadSavedCertDERLocked() -> Data? {
        if let meta = loadPublicMetadataLocked(), !meta.certificateDER.isEmpty {
            return meta.certificateDER
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceNamespace,
            kSecAttrAccount as String: certDERAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var ref: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &ref)
        if status == errSecSuccess {
            return ref as? Data
        }
        return nil
    }

    private func saveCertDERLocked(macId: UUID, certDER: Data) throws {
        if publicMetadataURL != nil {
            savePublicMetadataIfNeeded(macId: macId, certDER: certDER)
            return
        }
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceNamespace,
            kSecAttrAccount as String: certDERAccount
        ] as CFDictionary)
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceNamespace,
            kSecAttrAccount as String: certDERAccount,
            kSecValueData as String: certDER,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw WiFiCryptoError.keychainFailure(status, "store TLS certificate DER")
        }
    }

    public static func spkiSHA256Hex(for publicKey: Certificate.PublicKey) throws -> String {
        let rawPoint = Data(publicKey.subjectPublicKeyInfoBytes)
        let spkiDER = try P256.Signing.PublicKey(x963Representation: rawPoint).derRepresentation
        return spkiDER.sha256LowercaseHex()
    }

    public static func spkiSHA256Hex(certificateDER: Data) throws -> String {
        let cert = try Certificate(derEncoded: Array(certificateDER))
        return try spkiSHA256Hex(for: cert.publicKey)
    }

    public static func resolvedCertificateDER(for secIdentity: SecIdentity) throws -> Data {
        var resolvedCert: SecCertificate?
        let status = SecIdentityCopyCertificate(secIdentity, &resolvedCert)
        guard status == errSecSuccess, let resolvedCert else {
            throw WiFiCryptoError.identityCreationFailed(status)
        }
        return SecCertificateCopyData(resolvedCert) as Data
    }

    private func createValidatedSecIdentity(for certificate: SecCertificate, expectedSPKI: String, expectedDER: Data) -> SecIdentity? {
        var identity: SecIdentity?
        let status = SecIdentityCreateWithCertificate(nil, certificate, &identity)
        guard status == errSecSuccess, let identity else { return nil }
        guard let resolvedDER = try? Self.resolvedCertificateDER(for: identity),
              resolvedDER == expectedDER,
              let resolvedSPKI = try? Self.spkiSHA256Hex(certificateDER: resolvedDER),
              ConstantTime.equals(resolvedSPKI, expectedSPKI) else {
            return nil
        }
        return identity
    }

    private func isCertificateValidAndMatchesSPKI(certDER: Data, expectedSPKI: String) throws -> Bool {
        let cert = try Certificate(derEncoded: Array(certDER))
        let certSPKI = try Self.spkiSHA256Hex(for: cert.publicKey)
        guard ConstantTime.equals(certSPKI, expectedSPKI) else {
            return false
        }
        let now = Date()
        // Renew proactively if expired or within 14 days of expiry.
        return cert.notValidBefore <= now && cert.notValidAfter > now.addingTimeInterval(14 * 24 * 3600)
    }

    private func generateSelfSignedLeafDER(
        macId: UUID,
        displayName: String,
        signer: Certificate.PrivateKey
    ) throws -> Data {
        let now = Date()
        let notBefore = now.addingTimeInterval(-60)
        let notAfter = now.addingTimeInterval(365 * 24 * 3600)
        let subject = try DistinguishedName {
            CommonName("DroidBridge \(macId.uuidString.lowercased())")
            OrganizationName("DroidBridge")
        }
        let extensions = try Certificate.Extensions {
            Critical(BasicConstraints.notCertificateAuthority)
            Critical(KeyUsage(digitalSignature: true))
            try ExtendedKeyUsage([ExtendedKeyUsage.Usage.serverAuth])
            SubjectKeyIdentifier(hash: signer.publicKey)
        }
        let cert = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: signer.publicKey,
            notValidBefore: notBefore,
            notValidAfter: notAfter,
            issuer: subject,
            subject: subject,
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: extensions,
            issuerPrivateKey: signer
        )
        var serializer = DER.Serializer()
        try cert.serialize(into: &serializer)
        return Data(serializer.serializedBytes)
    }
}
