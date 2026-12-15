import Foundation
import Testing
@testable import DroidBridgeWiFi

@Suite("LocalFolderGrantStore Phase 3 Preparation Tests")
struct LocalFolderGrantStoreTests {
    @Test("Enforces pair isolation, read-only default, symlink escape rejection, and depth limits")
    func pairIsolationPermissionsAndSymlinkContainment() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeGrantTest-\(UUID().uuidString)", isDirectory: true)
        let sharedDir = tmpRoot.appendingPathComponent("SharedDocs", isDirectory: true)
        let outsideDir = tmpRoot.appendingPathComponent("OutsideSecret", isDirectory: true)
        try FileManager.default.createDirectory(at: sharedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let safeFile = sharedDir.appendingPathComponent("report.pdf")
        try Data("ok".utf8).write(to: safeFile)
        let secretFile = outsideDir.appendingPathComponent("secret.txt")
        try Data("nope".utf8).write(to: secretFile)
        let escapeLink = sharedDir.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: outsideDir)

        let storeURL = tmpRoot.appendingPathComponent("grants.json")
        let store = LocalFolderGrantStore(storageURL: storeURL)
        let pairA = UUID()
        let pairB = UUID()

        let grant = try store.addGrant(pairId: pairA, folderURL: sharedDir, access: .readOnly, createSecurityScopedBookmark: false)
        #expect(store.listGrants(for: pairA).count == 1)
        #expect(store.listGrants(for: pairB).isEmpty)

        // Read allowed, write denied on read_only
        let resolvedSafe = try store.resolvePath(["report.pdf"], inGrant: grant.grantId, pairId: pairA, requireWrite: false)
        #expect(resolvedSafe.lastPathComponent == "report.pdf")
        #expect(throws: LocalGrantPathError.readOnlyDenied) {
            try store.resolvePath(["new.txt"], inGrant: grant.grantId, pairId: pairA, requireWrite: true)
        }

        // Cross-pair denied
        #expect(throws: LocalGrantPathError.crossPairDenied) {
            try store.resolvePath(["report.pdf"], inGrant: grant.grantId, pairId: pairB, requireWrite: false)
        }

        // Traversal, control char, depth > 32, and symlink escape rejected
        #expect(throws: LocalGrantPathError.invalidRelativePath) {
            try store.resolvePath(["..", "OutsideSecret", "secret.txt"], inGrant: grant.grantId, pairId: pairA)
        }
        #expect(throws: LocalGrantPathError.invalidRelativePath) {
            try store.resolvePath(["bad\u{0000}name"], inGrant: grant.grantId, pairId: pairA)
        }
        let tooDeep = Array(repeating: "sub", count: 33)
        #expect(throws: LocalGrantPathError.depthExceeded) {
            try store.resolvePath(tooDeep, inGrant: grant.grantId, pairId: pairA)
        }
        #expect(throws: LocalGrantPathError.symlinkEscape) {
            try store.resolvePath(["escape", "secret.txt"], inGrant: grant.grantId, pairId: pairA)
        }

        // Opt-in read_write & revocation cleanup
        _ = try store.setAccessLevel(grantId: grant.grantId, pairId: pairA, access: .readWrite)
        let writable = try store.resolvePath(["sub", "new.txt"], inGrant: grant.grantId, pairId: pairA, requireWrite: true)
        #expect(writable.lastPathComponent == "new.txt")

        try store.revokeAllGrants(for: pairA)
        #expect(store.listGrants(for: pairA).isEmpty)
        #expect(throws: LocalGrantPathError.grantNotFound) {
            try store.resolvePath(["report.pdf"], inGrant: grant.grantId, pairId: pairA)
        }
    }
}
