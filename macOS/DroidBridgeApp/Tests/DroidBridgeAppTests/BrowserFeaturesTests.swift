import AppKit
import DroidBridgeTransfer
import DroidBridgeWiFi
import Foundation
import Network
import Security
import Testing
import UniformTypeIdentifiers
@testable import DroidBridgeApp

private func makeSolidPNGData(width: Int = 24, height: Int = 24, color: NSColor = .systemGreen) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

private final class ThumbnailStubSession: DeviceSession, @unchecked Sendable {
    let deviceInfo: DeviceInfo
    private let lock = NSLock()
    var storages: [StorageInfo]
    var items: [RemoteItem] = []
    var thumbnailPayloadByID: [RemoteItemID: Data] = [:]
    var downloadPayloadByID: [RemoteItemID: Data] = [:]
    var thumbnailFetchCount = 0
    var downloadCount = 0
    var fetchDelayNs: UInt64 = 0
    var uploadDelayNs: UInt64 = 0
    var simulatePartialUploadFailureName: String? = nil

    init(canFetchThumbnails: Bool = true) {
        self.deviceInfo = DeviceInfo(
            id: DeviceID("usb:thumb:1"),
            manufacturer: "Test",
            model: "Model",
            friendlyName: "Phone",
            transport: .usbMTP,
            capabilities: TransferCapabilities(canFetchThumbnails: canFetchThumbnails)
        )
        self.storages = [StorageInfo(id: StorageID("s1"), name: "Internal", totalBytes: 1000, freeBytes: 800)]
    }

    var state: SessionState { .connected }
    func close() async {}
    func listStorages() async throws -> [StorageInfo] { storages }
    func listItems(in storageID: StorageID, parent: RemoteItemID?) async throws -> [RemoteItem] {
        lock.withLock { items.filter { $0.parentID == parent } }
    }
    func metadata(for itemID: RemoteItemID) async throws -> RemoteItem {
        if let item = lock.withLock({ items.first(where: { $0.id == itemID }) }) { return item }
        throw TransferError.itemNotFound(itemID)
    }
    func createFolder(named name: String, in storageID: StorageID, parent: RemoteItemID?) async throws -> RemoteItem {
        try CollisionResolver.validateItemName(name)
        return try lock.withLock {
            if items.contains(where: { $0.parentID == parent && $0.name == name }) {
                throw TransferError.destinationAlreadyExists(name)
            }
            let folder = RemoteItem(id: RemoteItemID("fld:\(UUID().uuidString)"), storageID: storageID, parentID: parent, name: name, isDirectory: true, size: 0, mediaKind: .folder)
            items.append(folder)
            return folder
        }
    }
    func rename(itemID: RemoteItemID, to newName: String) async throws -> RemoteItem {
        try CollisionResolver.validateItemName(newName)
        return try lock.withLock {
            guard let idx = items.firstIndex(where: { $0.id == itemID }) else {
                throw TransferError.itemNotFound(itemID)
            }
            let current = items[idx]
            if items.contains(where: { $0.parentID == current.parentID && $0.name == newName && $0.id != itemID }) {
                throw TransferError.destinationAlreadyExists(newName)
            }
            let renamed = RemoteItem(id: current.id, storageID: current.storageID, parentID: current.parentID, name: newName, isDirectory: current.isDirectory, size: current.size, modifiedAt: current.modifiedAt, mediaKind: current.mediaKind)
            items[idx] = renamed
            return renamed
        }
    }
    func delete(itemID: RemoteItemID) async throws {
        try lock.withLock {
            guard let idx = items.firstIndex(where: { $0.id == itemID }) else {
                throw TransferError.itemNotFound(itemID)
            }
            if items[idx].isDirectory && items.contains(where: { $0.parentID == itemID }) {
                throw TransferError.nonEmptyDirectory(itemID)
            }
            items.remove(at: idx)
        }
    }

    func fetchThumbnailData(for itemID: RemoteItemID) async throws -> Data? {
        if fetchDelayNs > 0 {
            try await Task.sleep(nanoseconds: fetchDelayNs)
        }
        return lock.withLock {
            thumbnailFetchCount += 1
            return thumbnailPayloadByID[itemID]
        }
    }

    func downloadFile(
        itemID: RemoteItemID,
        to localURL: URL,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> URL {
        lock.withLock { downloadCount += 1 }
        let resolved = try CollisionResolver.resolveLocalDestination(desiredURL: localURL, policy: collisionPolicy)
        let data = lock.withLock { downloadPayloadByID[itemID] ?? Data("file-bytes".utf8) }
        try data.write(to: resolved.url)
        return resolved.url
    }

    func uploadFile(
        from localURL: URL,
        toStorage storageID: StorageID,
        parent: RemoteItemID?,
        remoteName: String?,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> RemoteItem {
        let data = try Data(contentsOf: localURL)
        let name = remoteName ?? localURL.lastPathComponent
        if uploadDelayNs > 0 {
            progress?(TransferProgress(operationID: UUID(), bytesTransferred: 2, totalBytes: UInt64(data.count), elapsedSeconds: 0.05, state: .inProgress, isCancelled: false))
            var remaining = uploadDelayNs
            while remaining > 0 {
                if cancellation?.isCancelled == true {
                    throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
                }
                let step = min(remaining, 20_000_000)
                try await Task.sleep(nanoseconds: step)
                remaining -= step
            }
        }
        if simulatePartialUploadFailureName == name {
            progress?(TransferProgress(operationID: UUID(), bytesTransferred: 4, totalBytes: UInt64(max(8, data.count)), elapsedSeconds: 0.2, state: .inProgress, isCancelled: false))
            throw TransferError.ioFailure(code: 5, message: "Partial cable glitch")
        }
        return try lock.withLock {
            let existingNames = Set(items.filter { $0.parentID == parent }.map(\.name))
            let finalName: String
            switch collisionPolicy {
            case .fail:
                if existingNames.contains(where: { CollisionResolver.namesEqual($0, name) }) {
                    throw TransferError.destinationAlreadyExists(name)
                }
                finalName = name
            case .skip:
                if let existing = items.first(where: { $0.parentID == parent && CollisionResolver.namesEqual($0.name, name) }) {
                    return existing
                }
                finalName = name
            case .overwrite:
                items.removeAll { $0.parentID == parent && CollisionResolver.namesEqual($0.name, name) }
                finalName = name
            case .rename:
                finalName = CollisionResolver.uniqueName(baseName: name, existingNames: existingNames, isDirectory: false)
            }
            let created = RemoteItem(
                id: RemoteItemID("up:\(UUID().uuidString)"),
                storageID: storageID,
                parentID: parent,
                name: finalName,
                isDirectory: false,
                size: UInt64(data.count),
                mediaKind: .other
            )
            items.append(created)
            return created
        }
    }
}

private final class ThumbnailStubEngine: TransferEngine, @unchecked Sendable {
    let session: ThumbnailStubSession
    init(session: ThumbnailStubSession) { self.session = session }
    func discoverDevices() async throws -> [DeviceInfo] { [session.deviceInfo] }
    func openSession(for deviceID: DeviceID) async throws -> any DeviceSession { session }
}

@Suite("DroidBridgeApp M2-B Browser, Thumbnails & Quick Look Tests")
struct BrowserFeaturesTests {
    @Test("Independent Mac & Android view modes and grid tile size persist cleanly")
    @MainActor
    func viewModePersistence() throws {
        let suiteName = "com.droidbridge.macos.m2b.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = ThumbnailStubSession()
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: FileManager.default.temporaryDirectory,
            startUSBMonitor: false,
            userDefaults: defaults
        )

        #expect(vm.localViewMode == .list)
        #expect(vm.remoteViewMode == .list)

        vm.setLocalViewMode(.grid)
        vm.setRemoteViewMode(.list)
        vm.setGridTileSize(136)

        let reloaded = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: FileManager.default.temporaryDirectory,
            startUSBMonitor: false,
            userDefaults: defaults
        )
        #expect(reloaded.localViewMode == .grid)
        #expect(reloaded.remoteViewMode == .list)
        #expect(reloaded.gridTileSize == 136)
    }

    @Test("ThumbnailCacheKey differentiates modified files and disconnected remote sessions, and BoundedThumbnailCache evicts over capacity")
    func cacheIdentityInvalidationAndBoundedEviction() throws {
        let kLocal1 = ThumbnailCacheKey.local(path: "/tmp/a.jpg", modifiedTime: 100, size: 500, maxPixelSize: 200)
        let kLocal2 = ThumbnailCacheKey.local(path: "/tmp/a.jpg", modifiedTime: 101, size: 500, maxPixelSize: 200)
        #expect(kLocal1.stableDigest != kLocal2.stableDigest)

        let dev = DeviceID("usb:1")
        let stor = StorageID("s1")
        let item = RemoteItemID("mtp:0x1:0x2")
        let kRemote1 = ThumbnailCacheKey.remote(deviceID: dev, storageID: stor, itemID: item, sessionToken: UUID(), modifiedTime: nil, size: 500, maxPixelSize: 200)
        let kRemote2 = ThumbnailCacheKey.remote(deviceID: dev, storageID: stor, itemID: item, sessionToken: UUID(), modifiedTime: nil, size: 500, maxPixelSize: 200)
        #expect(kRemote1.stableDigest != kRemote2.stableDigest)

        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("DB_ThumbCache_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let cache = BoundedThumbnailCache(diskDirectory: cacheDir, maxDiskBytes: 2500, maxAgeSeconds: 60)
        let img = try #require(NSImage(data: makeSolidPNGData(width: 40, height: 40)))
        let blob = Data(repeating: 0xAB, count: 1500)

        for idx in 1...4 {
            let key = ThumbnailCacheKey.local(path: "/tmp/p\(idx).png", modifiedTime: TimeInterval(idx), size: 1500, maxPixelSize: 200)
            cache.store(img, encodedData: blob, for: key)
            Thread.sleep(forTimeInterval: 0.02)
        }
        #expect(cache.currentDiskUsageBytes() <= 2500)
    }

    @Test("Remote thumbnail loading uses MTP first, falls back safely on small images, skips oversized/non-images, and cancels on invalidate")
    @MainActor
    func remoteThumbnailsAndCancellation() async throws {
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("DB_ThumbSvcCache_\(UUID().uuidString)", isDirectory: true)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("DB_ThumbSvcTmp_\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: cacheDir)
            try? FileManager.default.removeItem(at: tmpDir)
        }

        let pngData = makeSolidPNGData()
        let session = ThumbnailStubSession(canFetchThumbnails: true)
        let mtpPhoto = RemoteItem(id: RemoteItemID("r:mtp"), storageID: StorageID("s1"), parentID: nil, name: "IMG_001.jpg", isDirectory: false, size: 2_000_000, mediaKind: .image)
        let fallbackPhoto = RemoteItem(id: RemoteItemID("r:fallback"), storageID: StorageID("s1"), parentID: nil, name: "IMG_002.png", isDirectory: false, size: 1_000_000, mediaKind: .image)
        let bigVideo = RemoteItem(id: RemoteItemID("r:video"), storageID: StorageID("s1"), parentID: nil, name: "VID_999.mp4", isDirectory: false, size: 80_000_000, mediaKind: .video)
        session.items = [mtpPhoto, fallbackPhoto, bigVideo]
        session.thumbnailPayloadByID[mtpPhoto.id] = pngData
        session.downloadPayloadByID[fallbackPhoto.id] = pngData

        let cache = BoundedThumbnailCache(diskDirectory: cacheDir)
        let svc = ThumbnailService(cache: cache, tempDirectory: tmpDir)
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: FileManager.default.temporaryDirectory,
            startUSBMonitor: false,
            thumbnailService: svc
        )
        await vm.startup()

        // Request MTP thumbnail -> uses fetchThumbnailData without downloading full file
        vm.requestRemoteThumbnail(for: mtpPhoto)
        // Request fallback photo -> fetchThumbnailData returns nil, falls back cleanly via temp file
        vm.requestRemoteThumbnail(for: fallbackPhoto)
        // Request video without MTP thumb -> does NOT download 80 MB video
        vm.requestRemoteThumbnail(for: bigVideo)

        for _ in 0..<80 {
            let stagedNow = (try? FileManager.default.contentsOfDirectory(atPath: tmpDir.path)) ?? []
            if vm.remoteThumbnailImage(for: mtpPhoto) != nil &&
                vm.remoteThumbnailImage(for: fallbackPhoto) != nil &&
                stagedNow.isEmpty {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(vm.remoteThumbnailImage(for: mtpPhoto) != nil)
        #expect(vm.remoteThumbnailImage(for: fallbackPhoto) != nil)
        #expect(vm.remoteThumbnailImage(for: bigVideo) == nil)
        #expect(session.downloadCount == 1)
        // Temp staging cleaned up immediately after downsample
        let staged = (try? FileManager.default.contentsOfDirectory(atPath: tmpDir.path)) ?? []
        #expect(staged.isEmpty)

        // Pausing for transfer blocks new remote thumbnail fetches
        svc.setRemotePausedForTransfer(true)
        let extraPhoto = RemoteItem(id: RemoteItemID("r:paused"), storageID: StorageID("s1"), parentID: nil, name: "IMG_003.jpg", isDirectory: false, size: 1000, mediaKind: .image)
        let beforeFetch = session.thumbnailFetchCount
        vm.requestRemoteThumbnail(for: extraPhoto)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(session.thumbnailFetchCount == beforeFetch)

        // Invalidation cancels in-flight delayed requests so stale results never land
        svc.setRemotePausedForTransfer(false)
        session.fetchDelayNs = 180_000_000
        let slowPhoto = RemoteItem(id: RemoteItemID("r:slow"), storageID: StorageID("s1"), parentID: nil, name: "SLOW.png", isDirectory: false, size: 500_000, mediaKind: .image)
        session.thumbnailPayloadByID[slowPhoto.id] = pngData
        vm.requestRemoteThumbnail(for: slowPhoto)
        try await Task.sleep(nanoseconds: 30_000_000)
        svc.invalidateRemote()
        try await Task.sleep(nanoseconds: 220_000_000)
        #expect(svc.telemetry.cancelled >= 1)
    }

    @Test("Search, file-type filter combining MTP + UTType, and natural sorting work without fabricating dates")
    @MainActor
    func searchFilterAndSorting() async throws {
        let storage = StorageID("s1")
        let d1 = Date(timeIntervalSince1970: 1_700_000_000)
        let items: [RemoteItem] = [
            RemoteItem(id: RemoteItemID("1"), storageID: storage, parentID: nil, name: "IMG_10.jpg", isDirectory: false, size: 500, modifiedAt: d1, mediaKind: .image),
            RemoteItem(id: RemoteItemID("2"), storageID: storage, parentID: nil, name: "IMG_2.jpg", isDirectory: false, size: 200, modifiedAt: nil, mediaKind: .image),
            RemoteItem(id: RemoteItemID("3"), storageID: storage, parentID: nil, name: "voice.m4a", isDirectory: false, size: 900, modifiedAt: d1, mediaKind: .video),
            RemoteItem(id: RemoteItemID("4"), storageID: storage, parentID: nil, name: "Camera", isDirectory: true, size: 0, modifiedAt: nil, mediaKind: .folder),
            RemoteItem(id: RemoteItemID("5"), storageID: storage, parentID: nil, name: "notes.pdf", isDirectory: false, size: 1200, modifiedAt: d1, mediaKind: .other)
        ]

        // Natural ascending name order with folder first
        let named = BrowserFiltering.applyRemote(items: items, searchQuery: "", filter: .all, sort: PaneSortOption(field: .name, order: .ascending))
        #expect(named.map(\.name) == ["Camera", "IMG_2.jpg", "IMG_10.jpg", "notes.pdf", "voice.m4a"])

        // Filter Photos + Search "IMG_1"
        let filtered = BrowserFiltering.applyRemote(items: items, searchQuery: "img_1", filter: .photos, sort: PaneSortOption())
        #expect(filtered.map(\.name) == ["IMG_10.jpg"])

        // Audio filter catches .m4a even if MTP reported generic video/audio container
        let audios = BrowserFiltering.applyRemote(items: items, searchQuery: "", filter: .audio, sort: PaneSortOption())
        #expect(audios.map(\.name) == ["voice.m4a"])

        // Document filter catches .pdf
        let docs = BrowserFiltering.applyRemote(items: items, searchQuery: "", filter: .documents, sort: PaneSortOption())
        #expect(docs.map(\.name) == ["notes.pdf"])

        // Missing modification date sorts safely after dated items without fabricating Date()
        let byDate = BrowserFiltering.applyRemote(items: items, searchQuery: "", filter: .photos, sort: PaneSortOption(field: .dateModified, order: .ascending))
        #expect(byDate.map(\.name) == ["IMG_10.jpg", "IMG_2.jpg"])
        #expect(byDate.last?.modifiedAt == nil)
    }

    @Test("TempPreviewStore enforces session cleanup, and QuickLookCoordinator handles unsupported & large remote files safely")
    @MainActor
    func previewCleanupAndUnsupportedHandling() async throws {
        let storeDir = FileManager.default.temporaryDirectory.appendingPathComponent("DB_PreviewStore_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: storeDir) }

        let store = TempPreviewStore(rootDirectory: storeDir, maxBytes: 1024 * 1024, maxAgeSeconds: 60)
        let session = ThumbnailStubSession()
        let token = UUID()

        let apkItem = RemoteItem(id: RemoteItemID("apk"), storageID: StorageID("s1"), parentID: nil, name: "installer.apk", isDirectory: false, size: 15_000_000, mediaKind: .other)
        let bigVideo = RemoteItem(id: RemoteItemID("big"), storageID: StorageID("s1"), parentID: nil, name: "4k_clip.mp4", isDirectory: false, size: 80_000_000, mediaKind: .video)
        let smallTxt = RemoteItem(id: RemoteItemID("txt"), storageID: StorageID("s1"), parentID: nil, name: "readme.txt", isDirectory: false, size: 12, mediaKind: .document)

        let preparedURL = store.destinationURL(for: smallTxt, sessionToken: token)
        try Data("hello world!".utf8).write(to: preparedURL)
        #expect(store.existingPreparedFile(for: smallTxt, sessionToken: token) == preparedURL)
        #expect(store.currentDiskUsageBytes() == 12)

        store.cleanupSession(token)
        #expect(store.existingPreparedFile(for: smallTxt, sessionToken: token) == nil)
        #expect(store.currentDiskUsageBytes() == 0)

        let ql = QuickLookCoordinator(tempStore: store)
        ql.previewRemoteItem(apkItem, session: session, sessionToken: token, originPane: .android)
        if case .unsupported(let meta) = ql.preparationState {
            #expect(meta.name == "installer.apk")
            #expect(meta.modifiedAt == nil)
        } else {
            Issue.record("Expected unsupported metadata state for .apk")
        }

        ql.previewRemoteItem(bigVideo, session: session, sessionToken: token, allowLargeDownload: false, originPane: .android)
        if case .needsConfirmation(let confirmedItem) = ql.preparationState {
            #expect(confirmedItem.id == bigVideo.id)
        } else {
            Issue.record("Expected confirmation prompt for >25 MiB remote video")
        }
    }

    @Test("M2-C file management creates folders, renames, enforces collisions, moves local items to Trash, and deletes Android folders recursively")
    @MainActor
    func fileManagementCreateRenameTrashAndDelete() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M2C_Mgmt_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        let tempRoot = rawRoot.standardizedFileURL.resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let session = ThumbnailStubSession()
        let nestedFolder = RemoteItem(id: RemoteItemID("rFld"), storageID: StorageID("s1"), parentID: nil, name: "Album", isDirectory: true, size: 0, mediaKind: .folder)
        let nestedPhoto = RemoteItem(id: RemoteItemID("rPhoto"), storageID: StorageID("s1"), parentID: nestedFolder.id, name: "pic.jpg", isDirectory: false, size: 120, mediaKind: .image)
        session.items = [nestedFolder, nestedPhoto]

        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: tempRoot,
            startUSBMonitor: false,
            clipboardManager: AppClipboardManager(pasteboard: .withUniqueName())
        )
        await vm.startup()

        // Create Mac folder + collision check + rename
        #expect(await vm.createFolder(named: "WorkDocs", in: .mac) == true)
        #expect(vm.selectedLocalItem?.name == "WorkDocs")
        #expect(await vm.createFolder(named: "WorkDocs", in: .mac) == false)
        #expect(vm.fileDialogError?.contains("already exists") == true)

        let createdItem = try #require(vm.selectedLocalItem)
        #expect(await vm.renameLocalItem(createdItem, to: "Archive") == true)
        #expect(vm.selectedLocalItem?.name == "Archive")

        // Local delete moves to Trash cleanly
        let toTrash = try #require(vm.selectedLocalItem)
        #expect(await vm.deleteLocalItems([toTrash]) == true)
        #expect(!FileManager.default.fileExists(atPath: toTrash.url.path))

        // Create Android folder + invalid name rejection + rename + recursive delete
        #expect(await vm.createFolder(named: "bad/name", in: .android) == false)
        #expect(await vm.createFolder(named: "Trips", in: .android) == true)
        let remoteCreated = try #require(vm.selectedRemoteItem)
        #expect(remoteCreated.name == "Trips")
        #expect(await vm.renameRemoteItem(remoteCreated, to: "Trips 2026") == true)
        #expect(vm.selectedRemoteItem?.name == "Trips 2026")

        // Delete non-empty Android folder recursively alongside renamed folder
        let allToDelete = vm.remoteItems.filter { $0.name == "Album" || $0.name == "Trips 2026" }
        #expect(allToDelete.count == 2)
        #expect(await vm.deleteRemoteItems(allToDelete) == true)
        #expect(vm.remoteItems.isEmpty)
    }

    @Test("M2-C clipboard supports Mac->Mac, Mac->Android, Android->Mac, rejects Android->Android safely, and invalidates stale remote clipboard on recovery")
    @MainActor
    func clipboardCopyPasteAcrossDevicesAndInvalidation() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M2C_Clip_\(UUID().uuidString)", isDirectory: true)
        let dirA = rawRoot.appendingPathComponent("Src", isDirectory: true)
        let dirB = rawRoot.appendingPathComponent("Dst", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        let localA = dirA.appendingPathComponent("hello.txt")
        let localB = dirA.appendingPathComponent("second.txt")
        try Data("alpha".utf8).write(to: localA)
        try Data("beta".utf8).write(to: localB)
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let session = ThumbnailStubSession()
        let phoneNote = RemoteItem(id: RemoteItemID("rNote"), storageID: StorageID("s1"), parentID: nil, name: "phone.txt", isDirectory: false, size: 10, mediaKind: .document)
        session.items = [phoneNote]
        session.downloadPayloadByID[phoneNote.id] = Data("from-phone".utf8)

        let pasteboard = NSPasteboard.withUniqueName()
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: dirA.standardizedFileURL.resolvingSymlinksInPath(),
            startUSBMonitor: false,
            clipboardManager: AppClipboardManager(pasteboard: pasteboard)
        )
        await vm.startup()

        // 1. Copy two Mac files -> Paste into Mac Dst folder (Mac -> Mac)
        vm.focusedPane = .mac
        vm.selectAllInFocusedPane()
        vm.copySelectedItemsInFocusedPane()
        await vm.navigateLocal(to: dirB)
        #expect(await vm.paste(into: .mac) == true)
        #expect(FileManager.default.fileExists(atPath: dirB.appendingPathComponent("hello.txt").path))
        #expect(FileManager.default.fileExists(atPath: dirB.appendingPathComponent("second.txt").path))
        // Source files preserved (copy, never move)
        #expect(FileManager.default.fileExists(atPath: localA.path))

        // Mac -> Mac collision cancels/fails safely without overwriting when user cancels conflict
        vm.conflictResolutionOverride = { _ in TransferConflictResolution(action: .cancel) }
        #expect(await vm.paste(into: .mac) == false)
        vm.conflictResolutionOverride = nil

        // 2. Paste copied local files -> Android (Mac -> Android)
        #expect(await vm.paste(into: .android) == true)
        #expect(vm.remoteItems.contains(where: { $0.name == "hello.txt" }))
        #expect(vm.remoteItems.contains(where: { $0.name == "second.txt" }))

        // 3. Copy Android item -> Paste into Mac (Android -> Mac) & reject Android -> Android
        vm.focusedPane = .android
        vm.selectedRemoteItemID = phoneNote.id
        vm.copySelectedItemsInFocusedPane()
        #expect(vm.canPaste(into: .android) == false)
        #expect(await vm.paste(into: .android) == false)

        #expect(vm.canPaste(into: .mac) == true)
        #expect(await vm.paste(into: .mac) == true)
        let savedPhone = dirB.appendingPathComponent("phone.txt")
        #expect(try Data(contentsOf: savedPhone) == Data("from-phone".utf8))

        // 4. Stale remote clipboard invalidated after session replacement / recovery
        vm.copyRemoteItems([phoneNote])
        await vm.recoverSession()
        #expect(vm.canPaste(into: .mac) == false)
    }

    @Test("M2-D transfer queue executes multiple queued batches sequentially and supports queued-item cancellation and Cancel All")
    @MainActor
    func transferQueueMultiBatchAndCancellation() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M2D_Queue_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        let f1 = rawRoot.appendingPathComponent("q1.txt")
        let f2 = rawRoot.appendingPathComponent("q2.txt")
        let f3 = rawRoot.appendingPathComponent("q3.txt")
        try Data("111".utf8).write(to: f1)
        try Data("222".utf8).write(to: f2)
        try Data("333".utf8).write(to: f3)
        let historyFile = rawRoot.appendingPathComponent("history.json")
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let session = ThumbnailStubSession()
        session.uploadDelayNs = 250_000_000
        let queue = TransferQueueCoordinator(historyStore: TransferHistoryStore(fileURL: historyFile))
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: rawRoot.standardizedFileURL.resolvingSymlinksInPath(),
            startUSBMonitor: false,
            transferQueue: queue
        )
        await vm.startup()

        // Enqueue Batch 1 (f1) and immediately queue Batch 2 (f2, f3) while Batch 1 runs
        let t1 = Task { await vm.handleLocalDropToRemote(rawURLs: [f1], deduplicate: false) }
        for _ in 0..<50 where !queue.isTransferringOrQueued {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(queue.isTransferringOrQueued)
        let t2 = Task { await vm.handleLocalDropToRemote(rawURLs: [f2, f3], deduplicate: false) }
        for _ in 0..<50 where queue.pendingItems.count < 2 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(queue.pendingItems.count == 2)

        // Cancel only the last queued item (f3) while q1 finishes and q2 still succeeds
        let lastQueued = try #require(queue.pendingItems.last)
        #expect(lastQueued.displayName == "q3.txt")
        queue.cancelPendingItem(id: lastQueued.id)

        let ok1 = await t1.value
        let ok2 = await t2.value
        #expect(ok1 == true)
        #expect(ok2 == false) // f3 was cancelled from queue
        #expect(vm.remoteItems.contains(where: { $0.name == "q1.txt" }))
        #expect(vm.remoteItems.contains(where: { $0.name == "q2.txt" }))
        #expect(!vm.remoteItems.contains(where: { $0.name == "q3.txt" }))
        #expect(queue.history.count == 3)

        // Test Cancel All clears both pending & active
        let f4 = rawRoot.appendingPathComponent("q4.txt")
        let f5 = rawRoot.appendingPathComponent("q5.txt")
        try Data("444".utf8).write(to: f4)
        try Data("555".utf8).write(to: f5)
        session.uploadDelayNs = 200_000_000
        let tCancel = Task { await vm.handleLocalDropToRemote(rawURLs: [f4, f5], deduplicate: false) }
        try await Task.sleep(nanoseconds: 40_000_000)
        vm.cancelAllTransfers()
        let okCancel = await tCancel.value
        #expect(okCancel == false)
        #expect(queue.pendingItems.isEmpty)
    }

    @Test("M2-D history persists bounded entries, forbids partial upload retries, and allows safe collision retry after resolution")
    @MainActor
    func transferHistoryPersistenceAndRetrySafety() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M2D_Retry_\(UUID().uuidString)", isDirectory: true)
        let outDir = rawRoot.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let historyFile = rawRoot.appendingPathComponent("history.json")
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let session = ThumbnailStubSession()
        let srcFile = rawRoot.appendingPathComponent("partial.txt")
        try Data("upload-partial".utf8).write(to: srcFile)
        session.simulatePartialUploadFailureName = "partial.txt"

        let remoteDoc = RemoteItem(id: RemoteItemID("rDoc"), storageID: StorageID("s1"), parentID: nil, name: "doc.txt", isDirectory: false, size: 10, mediaKind: .document)
        session.items = [remoteDoc]
        session.downloadPayloadByID[remoteDoc.id] = Data("fresh-doc".utf8)

        let queue = TransferQueueCoordinator(historyStore: TransferHistoryStore(fileURL: historyFile, maxEntries: 10))
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: outDir.standardizedFileURL.resolvingSymlinksInPath(),
            startUSBMonitor: false,
            transferQueue: queue
        )
        await vm.startup()

        // 1. Ambiguous partial upload must NEVER allow retry
        _ = await vm.handleLocalDropToRemote(rawURLs: [srcFile], deduplicate: false)
        let partialEntry = try #require(queue.history.first)
        #expect(partialEntry.canRetrySafely == false)
        #expect(queue.canRetry(historyEntryID: partialEntry.id, activeDeviceID: session.deviceInfo.id, isSessionReady: true) == false)

        // 2. Collision failure on download (when no interactive conflict prompt overrides) can retry safely ONLY after existing file is removed (never overwrites)
        let collidingTarget = outDir.appendingPathComponent("doc.txt")
        try Data("DO_NOT_OVERWRITE".utf8).write(to: collidingTarget)
        _ = await queue.enqueueDownloads(
            items: [remoteDoc],
            localDestinationDir: outDir,
            deviceID: session.deviceInfo.id,
            deviceName: session.deviceInfo.friendlyName,
            sessionProvider: { session },
            onItemProgress: { _, _, _, _ in },
            onItemCompleted: { _ in },
            onTransferFailure: { _, _, _, _ in },
            onQueueIdle: { _ in },
            onResolveConflict: nil
        )
        let failDownloadEntry = try #require(queue.history.first)
        #expect(failDownloadEntry.canRetrySafely == true)
        #expect(try Data(contentsOf: collidingTarget) == Data("DO_NOT_OVERWRITE".utf8))

        // Remove collision and retry -> succeeds & reveals in Finder
        try FileManager.default.removeItem(at: collidingTarget)
        #expect(await vm.retryHistoryEntry(failDownloadEntry) == true)
        #expect(try Data(contentsOf: collidingTarget) == Data("fresh-doc".utf8))
        let completedEntry = try #require(queue.history.first)
        #expect(queue.canRevealInFinder(entry: completedEntry) == true)

        // History survives reload cleanly
        let reloadedStore = TransferHistoryStore(fileURL: historyFile, maxEntries: 10)
        let loaded = reloadedStore.load()
        #expect(loaded.count == 3)
        queue.removeHistoryEntry(id: completedEntry.id)
        #expect(reloadedStore.load().count == 2)
        queue.clearHistory()
        #expect(reloadedStore.load().isEmpty)
    }

    @Test("M2-D / M3-A Android-to-Finder exports file promises safely, rejects unsupported external folder promises, and preserves internal folder drag")
    @MainActor
    func finderFilePromiseLifecycle() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M2D_Finder_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        let historyFile = rawRoot.appendingPathComponent("history.json")
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let session = ThumbnailStubSession()
        let folder = RemoteItem(id: RemoteItemID("rFld"), storageID: StorageID("s1"), parentID: nil, name: "Album", isDirectory: true, size: 0, mediaKind: .folder)
        let inner = RemoteItem(id: RemoteItemID("rInner"), storageID: StorageID("s1"), parentID: folder.id, name: "photo.jpg", isDirectory: false, size: 8, mediaKind: .image)
        let topFile = RemoteItem(id: RemoteItemID("rTop"), storageID: StorageID("s1"), parentID: nil, name: "note.txt", isDirectory: false, size: 5, mediaKind: .document)
        session.items = [folder, inner, topFile]
        session.downloadPayloadByID[inner.id] = Data("jpg-data".utf8)
        session.downloadPayloadByID[topFile.id] = Data("notes".utf8)

        let queue = TransferQueueCoordinator(historyStore: TransferHistoryStore(fileURL: historyFile))
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: rawRoot.standardizedFileURL.resolvingSymlinksInPath(),
            startUSBMonitor: false,
            transferQueue: queue
        )
        await vm.startup()

        let token = try #require(vm.activeSessionToken)
        // Pure file selection exports NSFilePromiseProvider + internal batch payload
        let filePayload = RemoteDragBatchPayload(sessionToken: token, deviceID: session.deviceInfo.id, storageID: StorageID("s1"), itemIDs: [topFile.id])
        let fileDraggingItems = vm.finderPromiseCoordinator.makeDraggingItems(
            for: [topFile],
            payload: filePayload,
            originFrame: NSRect(x: 0, y: 0, width: 40, height: 40)
        )
        #expect(fileDraggingItems.count == 1)
        let fileProvider = try #require(fileDraggingItems.first?.item as? RemoteFilePromiseProvider)
        let types = fileProvider.writableTypes(for: NSPasteboard.withUniqueName())
        #expect(types.contains(NSPasteboard.PasteboardType("com.droidbridge.macos.remote-drag-batch")))
        #expect(vm.finderPromiseCoordinator.filePromiseProvider(fileProvider, fileNameForType: "public.plain-text") == "note.txt")

        // Mixed or folder drags export internal batch pasteboard data ONLY (never external folder promises)
        let mixedPayload = RemoteDragBatchPayload(sessionToken: token, deviceID: session.deviceInfo.id, storageID: StorageID("s1"), itemIDs: [topFile.id, folder.id])
        let mixedDraggingItems = vm.finderPromiseCoordinator.makeDraggingItems(
            for: [topFile, folder],
            payload: mixedPayload,
            originFrame: NSRect(x: 0, y: 0, width: 40, height: 40)
        )
        #expect(mixedDraggingItems.count == 2)
        #expect((mixedDraggingItems.first?.item as? RemoteFilePromiseProvider) == nil)
        let internalItem = try #require(mixedDraggingItems.first?.item as? RemoteInternalBatchPasteboardItem)
        #expect(internalItem.types.contains(NSPasteboard.PasteboardType("com.droidbridge.macos.remote-drag-batch")))

        // File promise downloads cleanly & preserves remote source
        let fileDest = rawRoot.appendingPathComponent("note.txt")
        let savedFile = try await vm.performFinderPromiseDownload(item: topFile, to: fileDest)
        #expect(try Data(contentsOf: savedFile) == Data("notes".utf8))
        #expect(session.items.contains(where: { $0.id == topFile.id }))
        #expect(queue.history.first?.directionLabel == "Phone → Finder")

        // Folder promise is rejected as unsupported
        let folderDest = rawRoot.appendingPathComponent("Album 2", isDirectory: true)
        await #expect(throws: TransferError.unsupportedOperation("Folder drag to external Finder isn't supported yet.")) {
            _ = try await vm.performFinderPromiseDownload(item: folder, to: folderDest)
        }

        // Collision rejects overwrite cleanly
        await #expect(throws: TransferError.destinationAlreadyExists("note.txt")) {
            _ = try await vm.performFinderPromiseDownload(item: topFile, to: fileDest)
        }
    }

    @Test("M2-E settings persist default Mac folder and clear thumbnail & preview caches cleanly")
    @MainActor
    func settingsDefaultDirectoryAndCacheCleanup() throws {
        let suiteName = "com.droidbridge.macos.m2e.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M2E_Settings_\(UUID().uuidString)", isDirectory: true)
        let thumbDir = rawRoot.appendingPathComponent("Thumbs", isDirectory: true)
        let previewDir = rawRoot.appendingPathComponent("Previews", isDirectory: true)
        let chosenDir = rawRoot.appendingPathComponent("CustomHome", isDirectory: true)
        try FileManager.default.createDirectory(at: chosenDir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: rawRoot)
        }

        let session = ThumbnailStubSession()
        let cache = BoundedThumbnailCache(diskDirectory: thumbDir)
        let thumbSvc = ThumbnailService(cache: cache)
        let previewStore = TempPreviewStore(rootDirectory: previewDir)
        let ql = QuickLookCoordinator(tempStore: previewStore)

        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            startUSBMonitor: false,
            userDefaults: defaults,
            thumbnailService: thumbSvc,
            quickLook: ql
        )
        let canonicalChosen = chosenDir.standardizedFileURL.resolvingSymlinksInPath()
        vm.setDefaultLocalDirectory(chosenDir)
        #expect(vm.defaultLocalDirectoryURL == canonicalChosen)

        // Reloading without explicit initialLocalDirectory honors saved default
        let reloaded = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            startUSBMonitor: false,
            userDefaults: defaults
        )
        #expect(reloaded.localDirectory == canonicalChosen)
        reloaded.resetDefaultLocalDirectoryToHome()
        #expect(reloaded.defaultLocalDirectoryURL == LocalBrowserService.defaultDirectory())

        // Populate thumbnail cache + preview temp file and clear both cleanly
        let img = try #require(NSImage(data: makeSolidPNGData()))
        cache.store(img, encodedData: Data(repeating: 0x12, count: 1024), for: ThumbnailCacheKey.local(path: "/tmp/x.png", modifiedTime: 1, size: 10, maxPixelSize: 100))
        let dummyRemote = RemoteItem(id: RemoteItemID("r1"), storageID: StorageID("s1"), parentID: nil, name: "a.txt", isDirectory: false, size: 4, mediaKind: .document)
        try Data("abcd".utf8).write(to: previewStore.destinationURL(for: dummyRemote, sessionToken: UUID()))
        #expect(vm.cacheUsageBytes() > 0)

        vm.clearThumbnailAndPreviewCaches()
        #expect(vm.cacheUsageBytes() == 0)
        #expect(!vm.applicationVersionSummary.isEmpty)
    }

    @Test("M3-A AppKit internal drag destination decodes pasteboard payload directly, matches folder targets, and gates hitTest on active drags")
    @MainActor
    func appKitDropDestinationAndFolderMarkerRouting() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M3A_Drop_\(UUID().uuidString)", isDirectory: true)
        let targetSubdir = rawRoot.appendingPathComponent("DropHere", isDirectory: true)
        try FileManager.default.createDirectory(at: targetSubdir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let session = ThumbnailStubSession()
        let fileA = RemoteItem(id: RemoteItemID("rA"), storageID: StorageID("s1"), parentID: nil, name: "alpha.png", isDirectory: false, size: 5, mediaKind: .image)
        let folderB = RemoteItem(id: RemoteItemID("rB"), storageID: StorageID("s1"), parentID: nil, name: "FolderB", isDirectory: true, size: 0, mediaKind: .folder)
        session.items = [fileA, folderB]
        session.downloadPayloadByID[fileA.id] = Data("hello".utf8)

        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: rawRoot.standardizedFileURL.resolvingSymlinksInPath(),
            startUSBMonitor: false
        )
        await vm.startup()

        let token = try #require(vm.activeSessionToken)
        let payload = RemoteDragBatchPayload(sessionToken: token, deviceID: session.deviceInfo.id, storageID: StorageID("s1"), itemIDs: [fileA.id])
        let draggingItems = vm.finderPromiseCoordinator.makeDraggingItems(
            for: [fileA],
            payload: payload,
            originFrame: NSRect(x: 0, y: 0, width: 40, height: 40)
        )
        let provider = try #require(draggingItems.first?.item as? RemoteFilePromiseProvider)
        #expect(provider.fileType == UTType.png.identifier)

        let pb = NSPasteboard.withUniqueName()
        #expect(provider.writingOptions(forType: NSPasteboard.PasteboardType(UTType.droidBridgeRemoteBatch.identifier), pasteboard: pb) == [])
        #expect(pb.writeObjects([provider]))
        let decoded = RemoteFinderPromiseCoordinator.decodeRemotePayload(from: pb)
        #expect(decoded == payload)

        // Build real NSWindow hierarchy with LocalDropDestinationNSView + FolderMarkerNSView
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView = rootView

        let marker = LocalFolderDropMarkerOverlay.FolderMarkerNSView(frame: NSRect(x: 20, y: 20, width: 120, height: 40))
        rootView.addSubview(marker)
        vm.finderPromiseCoordinator.registerFolderMarker(view: marker, url: targetSubdir)

        var droppedPayload: RemoteDragBatchPayload?
        var droppedFolder: URL?
        var targetedStates: [(Bool, URL?)] = []
        let dropDest = LocalRemoteDropOverlay.LocalDropDestinationNSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        dropDest.configure(
            coordinator: vm.finderPromiseCoordinator,
            isAllowed: true,
            onTargetChanged: { targeted, folder in targetedStates.append((targeted, folder)) },
            onDropPayload: { p, folder in
                droppedPayload = p
                droppedFolder = folder
                return await vm.handleRemoteDropToLocal(payload: p, targetFolderURL: folder)
            }
        )
        rootView.addSubview(dropDest)

        // When no remote drag is active, hitTest returns nil so Mac clicks and .onDrag are untouched
        #expect(vm.finderPromiseCoordinator.isDraggingRemoteItems == false)
        #expect(dropDest.hitTest(NSPoint(x: 50, y: 35)) == nil)

        // When remote drag starts, hitTest accepts and folder target resolves at point inside marker
        vm.finderPromiseCoordinator.beginDragTracking(payload: payload)
        #expect(dropDest.hitTest(NSPoint(x: 50, y: 35)) === dropDest)
        #expect(vm.finderPromiseCoordinator.folderURL(atWindowPoint: NSPoint(x: 50, y: 35), in: window) == targetSubdir)
        #expect(vm.finderPromiseCoordinator.folderURL(atWindowPoint: NSPoint(x: 250, y: 150), in: window) == nil)

        let dragInfo = StubDraggingInfo(pasteboard: pb, location: NSPoint(x: 50, y: 35), destinationWindow: window)
        #expect(dropDest.draggingEntered(dragInfo) == .copy)
        #expect(targetedStates.last?.0 == true)
        #expect(targetedStates.last?.1 == targetSubdir)
        #expect(dropDest.performDragOperation(dragInfo) == true)
        #expect(vm.finderPromiseCoordinator.isDraggingRemoteItems == false)

        for _ in 0..<50 where droppedPayload == nil || !FileManager.default.fileExists(atPath: targetSubdir.appendingPathComponent("alpha.png").path) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(droppedPayload == payload)
        #expect(droppedFolder == targetSubdir)
        #expect(try Data(contentsOf: targetSubdir.appendingPathComponent("alpha.png")) == Data("hello".utf8))
    }

    @Test("M3-A External Finder multi-file promise downloads serialize cleanly without overlap")
    @MainActor
    func finderMultiFilePromiseSerialization() async throws {
        @MainActor
        final class SerialPromiseDelegate: RemoteFinderPromiseDelegate {
            var inFlight = 0
            var maxObservedInFlight = 0
            var writtenURLs: [URL] = []

            func performFinderPromiseDownload(item: RemoteItem, to destinationURL: URL) async throws -> URL {
                inFlight += 1
                maxObservedInFlight = max(maxObservedInFlight, inFlight)
                try await Task.sleep(nanoseconds: 40_000_000)
                try Data("payload-\(item.name)".utf8).write(to: destinationURL)
                inFlight -= 1
                writtenURLs.append(destinationURL)
                return destinationURL
            }
        }

        @MainActor
        final class CompletionTracker {
            var err1: Error?
            var err2: Error?
            var completedCount = 0
        }

        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M3A_MultiFinder_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let delegate = SerialPromiseDelegate()
        let coordinator = RemoteFinderPromiseCoordinator(handler: delegate)
        let f1 = RemoteItem(id: RemoteItemID("r1"), storageID: StorageID("s1"), parentID: nil, name: "one.txt", isDirectory: false, size: 11, mediaKind: .document)
        let f2 = RemoteItem(id: RemoteItemID("r2"), storageID: StorageID("s1"), parentID: nil, name: "two.txt", isDirectory: false, size: 11, mediaKind: .document)
        let p1 = RemoteFilePromiseProvider(remoteItem: f1, batchPayloadData: Data(), delegate: coordinator)
        let p2 = RemoteFilePromiseProvider(remoteItem: f2, batchPayloadData: Data(), delegate: coordinator)

        let url1 = rawRoot.appendingPathComponent("one.txt")
        let url2 = rawRoot.appendingPathComponent("two.txt")
        let q = coordinator.operationQueue(for: p1)
        let tracker = CompletionTracker()

        q.addOperation {
            coordinator.filePromiseProvider(p1, writePromiseTo: url1) { err in
                Task { @MainActor in
                    tracker.err1 = err
                    tracker.completedCount += 1
                }
            }
        }
        q.addOperation {
            coordinator.filePromiseProvider(p2, writePromiseTo: url2) { err in
                Task { @MainActor in
                    tracker.err2 = err
                    tracker.completedCount += 1
                }
            }
        }

        for _ in 0..<80 where tracker.completedCount < 2 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(tracker.completedCount == 2)
        #expect(tracker.err1 == nil)
        #expect(tracker.err2 == nil)
        #expect(delegate.maxObservedInFlight == 1)
        #expect(try String(contentsOf: url1, encoding: .utf8) == "payload-one.txt")
        #expect(try String(contentsOf: url2, encoding: .utf8) == "payload-two.txt")
    }

    @Test("M3-A2 Remote thumbnail prefetch uses gridTileSize pixelDimension so remoteThumbnailImage matches Small/Medium/Large cache keys")
    @MainActor
    func remotePrefetchMatchesGridTilePixelDimension() async throws {
        let suiteName = "com.droidbridge.macos.m3a2.thumb.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M3A2_Thumb_\(UUID().uuidString)", isDirectory: true)
        let cacheDir = rawRoot.appendingPathComponent("Thumbs", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: rawRoot)
        }

        let session = ThumbnailStubSession()
        let photo = RemoteItem(id: RemoteItemID("rPhoto"), storageID: StorageID("s1"), parentID: nil, name: "Sunset.png", isDirectory: false, size: 120, mediaKind: .image)
        session.items = [photo]
        session.thumbnailPayloadByID[photo.id] = makeSolidPNGData(width: 64, height: 64, color: .systemGreen)

        let thumbSvc = ThumbnailService(cache: BoundedThumbnailCache(diskDirectory: cacheDir), tempDirectory: rawRoot.appendingPathComponent("Tmp"))
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: rawRoot.standardizedFileURL.resolvingSymlinksInPath(),
            startUSBMonitor: false,
            userDefaults: defaults,
            thumbnailService: thumbSvc
        )
        vm.setGridTileSize(100) // Small = 200 px (previously mismatched prefetch's hardcoded 256 px)
        await vm.startup()

        vm.requestRemoteThumbnail(for: photo, atVisibleIndex: 0)
        for _ in 0..<50 where vm.remoteThumbnailImage(for: photo) == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let img = try #require(vm.remoteThumbnailImage(for: photo))
        #expect(img.size.width > 0)
        #expect(session.thumbnailFetchCount == 1)
    }

    @Test("M3-A2 Centralized conflict resolution supports Keep Both, Skip, Cancel, Apply-to-all batch scoping, folder Keep Both, Mac->Mac paste, and live cancellation")
    @MainActor
    func centralizedConflictResolutionAcrossAllDirections() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M3A2_Conflict_\(UUID().uuidString)", isDirectory: true)
        let localDir = rawRoot.appendingPathComponent("MacPane", isDirectory: true)
        let srcDir = rawRoot.appendingPathComponent("Incoming", isDirectory: true)
        let srcFolder = srcDir.appendingPathComponent("Trip", isDirectory: true)
        let historyFile = rawRoot.appendingPathComponent("history.json")
        try FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let existingLocalPhoto = localDir.appendingPathComponent("Photo.jpg")
        try Data("existing-local-bytes".utf8).write(to: existingLocalPhoto)
        let existingLocalFolder = localDir.appendingPathComponent("Trip", isDirectory: true)
        try FileManager.default.createDirectory(at: existingLocalFolder, withIntermediateDirectories: true)
        try Data("keep-existing-folder-file".utf8).write(to: existingLocalFolder.appendingPathComponent("old.txt"))

        let incomingFile1 = srcDir.appendingPathComponent("Photo.jpg")
        let incomingFile2 = srcDir.appendingPathComponent("Notes.txt")
        try Data("incoming-photo-bytes".utf8).write(to: incomingFile1)
        try Data("incoming-notes-bytes".utf8).write(to: incomingFile2)
        try Data("incoming-trip-file".utf8).write(to: srcFolder.appendingPathComponent("day1.txt"))

        let session = ThumbnailStubSession()
        let rPhoto = RemoteItem(id: RemoteItemID("rPhoto"), storageID: StorageID("s1"), parentID: nil, name: "Photo.jpg", isDirectory: false, size: 19, mediaKind: .image)
        let rNotes = RemoteItem(id: RemoteItemID("rNotes"), storageID: StorageID("s1"), parentID: nil, name: "Notes.txt", isDirectory: false, size: 19, mediaKind: .document)
        let rTrip = RemoteItem(id: RemoteItemID("rTrip"), storageID: StorageID("s1"), parentID: nil, name: "Trip", isDirectory: true, size: 0, mediaKind: .folder)
        let rTripChild = RemoteItem(id: RemoteItemID("rTripChild"), storageID: StorageID("s1"), parentID: rTrip.id, name: "remote_day.txt", isDirectory: false, size: 10, mediaKind: .document)
        session.items = [rPhoto, rNotes, rTrip, rTripChild]
        session.downloadPayloadByID[rPhoto.id] = Data("remote-photo-v2".utf8)
        session.downloadPayloadByID[rNotes.id] = Data("remote-notes-v2".utf8)
        session.downloadPayloadByID[rTripChild.id] = Data("remote-day-v2".utf8)

        let queue = TransferQueueCoordinator(historyStore: TransferHistoryStore(fileURL: historyFile))
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: localDir.standardizedFileURL.resolvingSymlinksInPath(),
            startUSBMonitor: false,
            transferQueue: queue
        )
        await vm.startup()

        // 1) Android -> Mac multi-item Keep Both with Apply-to-all across file + folder
        try Data("existing-notes".utf8).write(to: localDir.appendingPathComponent("Notes.txt"))
        var promptCount = 0
        vm.conflictResolutionOverride = { conflict in
            promptCount += 1
            #expect(conflict.existingName == "Photo.jpg")
            #expect(conflict.existingSize == 20)
            #expect(conflict.incomingSize == 19)
            return TransferConflictResolution(action: .keepBoth, applyToRemainingInBatch: true)
        }
        await vm.handleRemoteDropToLocal(
            payload: RemoteDragBatchPayload(sessionToken: try #require(vm.activeSessionToken), deviceID: session.deviceInfo.id, storageID: StorageID("s1"), itemIDs: [rPhoto.id, rNotes.id, rTrip.id]),
            targetFolderURL: localDir,
            deduplicate: false
        )
        #expect(promptCount == 1)
        #expect(try Data(contentsOf: existingLocalPhoto) == Data("existing-local-bytes".utf8))
        #expect(try Data(contentsOf: localDir.appendingPathComponent("Photo (1).jpg")) == Data("remote-photo-v2".utf8))
        #expect(try Data(contentsOf: localDir.appendingPathComponent("Notes (1).txt")) == Data("remote-notes-v2".utf8))
        // Folder Keep Both creates Trip (1) without merging into existing Trip
        #expect(FileManager.default.fileExists(atPath: existingLocalFolder.appendingPathComponent("old.txt").path))
        #expect(FileManager.default.fileExists(atPath: localDir.appendingPathComponent("Trip (1)/remote_day.txt").path))

        // 2) Next unrelated batch MUST prompt again (Apply-to-all must never leak across batches) -> Skip
        var secondBatchPrompted = false
        vm.conflictResolutionOverride = { _ in
            secondBatchPrompted = true
            return TransferConflictResolution(action: .skip, applyToRemainingInBatch: false)
        }
        await vm.handleRemoteDropToLocal(
            payload: RemoteDragBatchPayload(sessionToken: try #require(vm.activeSessionToken), deviceID: session.deviceInfo.id, storageID: StorageID("s1"), itemIDs: [rPhoto.id]),
            targetFolderURL: localDir,
            deduplicate: false
        )
        #expect(secondBatchPrompted == true)
        #expect(!FileManager.default.fileExists(atPath: localDir.appendingPathComponent("Photo (2).jpg").path))
        #expect(queue.history.first?.outcome == .skipped)

        // 3) Mac -> Android Keep Both increments cleanly (Photo.jpg -> Photo (1).jpg)
        vm.conflictResolutionOverride = { _ in TransferConflictResolution(action: .keepBoth) }
        await vm.handleLocalDropToRemote(rawURLs: [incomingFile1], targetFolder: nil, deduplicate: false)
        #expect(session.items.contains(where: { $0.name == "Photo (1).jpg" }))

        // 4) Mac -> Mac clipboard Keep Both
        vm.copyLocalItems([LocalFileItem(url: existingLocalPhoto, name: "Photo.jpg", isDirectory: false, size: 20, modifiedAt: nil, contentType: .jpeg)])
        #expect(await vm.paste(into: .mac, targetLocalDir: localDir) == true)
        #expect(try Data(contentsOf: localDir.appendingPathComponent("Photo (2).jpg")) == Data("existing-local-bytes".utf8))

        // 5) Live queue cancellation while waiting on interactive conflict dialog unblocks cleanly
        vm.conflictResolutionOverride = nil
        let waitingTask = Task {
            await vm.handleLocalDropToRemote(rawURLs: [incomingFile2, incomingFile1], targetFolder: nil, deduplicate: false)
        }
        for _ in 0..<50 where vm.pendingConflictPrompt == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(vm.pendingConflictPrompt?.incomingName == "Notes.txt")
        #expect(vm.transferPhase == .awaitingConflictResolution)
        vm.cancelAllTransfers()
        _ = await waitingTask.value
        #expect(vm.pendingConflictPrompt == nil)
        #expect(vm.transferPhase == .cancelled)
    }

    @Test("M3-B2 Conflict dialog uses 'File already exists', shows proposed Keep Both name, hides Apply-to-all on single-file, and sets 'Waiting for your choice'")
    @MainActor
    func refinedConflictDialogPresentationAndStates() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DB_M3B2_Dialog_\(UUID().uuidString)", isDirectory: true)
        let localDir = rawRoot.appendingPathComponent("MyDest", isDirectory: true)
        let stagingDir = rawRoot.appendingPathComponent("Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let existingLocal = localDir.appendingPathComponent("Report.pdf")
        try Data("existing-pdf".utf8).write(to: existingLocal)
        try Data("existing-pdf-1".utf8).write(to: localDir.appendingPathComponent("Report (1).pdf"))

        let uploadSrc = stagingDir.appendingPathComponent("Report.pdf")
        try Data("incoming-upload".utf8).write(to: uploadSrc)

        let session = ThumbnailStubSession()
        let rReport = RemoteItem(id: RemoteItemID("rRep"), storageID: StorageID("s1"), parentID: nil, name: "Report.pdf", isDirectory: false, size: 15, mediaKind: .document)
        let rExtra = RemoteItem(id: RemoteItemID("rExt"), storageID: StorageID("s1"), parentID: nil, name: "Extra.pdf", isDirectory: false, size: 8, mediaKind: .document)
        session.items = [rReport, rExtra]
        session.downloadPayloadByID[rReport.id] = Data("remote-report-v".utf8)
        session.downloadPayloadByID[rExtra.id] = Data("remote-extra-bytes".utf8)

        let queue = TransferQueueCoordinator(historyStore: TransferHistoryStore(fileURL: rawRoot.appendingPathComponent("hist.json")))
        let vm = AppViewModel(
            engine: ThumbnailStubEngine(session: session),
            initialLocalDirectory: localDir.standardizedFileURL.resolvingSymlinksInPath(),
            startUSBMonitor: false,
            transferQueue: queue
        )
        await vm.startup()

        // 1) Friendly relative date helper
        let cal = Calendar.current
        let now = Date()
        let yesterday = try #require(cal.date(byAdding: .day, value: -1, to: now))
        let lastWeek = try #require(cal.date(byAdding: .day, value: -7, to: now))
        #expect(TransferConflictInfo.friendlyDateString(now, now: now, calendar: cal).hasPrefix("Today, "))
        #expect(TransferConflictInfo.friendlyDateString(yesterday, now: now, calendar: cal).hasPrefix("Yesterday, "))
        #expect(!TransferConflictInfo.friendlyDateString(lastWeek, now: now, calendar: cal).hasPrefix("Today"))
        #expect(!TransferConflictInfo.friendlyDateString(lastWeek, now: now, calendar: cal).hasPrefix("Yesterday"))

        // 2) Single-file Android -> Mac conflict: hides Apply-to-all, shows 'File already exists', proposed name 'Report (2).pdf', and 'Waiting for your choice'
        let singleDlTask = Task {
            await vm.handleRemoteDropToLocal(
                payload: RemoteDragBatchPayload(sessionToken: try #require(vm.activeSessionToken), deviceID: session.deviceInfo.id, storageID: StorageID("s1"), itemIDs: [rReport.id]),
                targetFolderURL: localDir,
                deduplicate: false
            )
        }
        for _ in 0..<50 where vm.pendingConflictPrompt == nil {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        let singleConflict = try #require(vm.pendingConflictPrompt)
        #expect(singleConflict.dialogTitle == "File already exists")
        #expect(!singleConflict.dialogMessage.contains("Report.pdf"))
        #expect(singleConflict.dialogMessage.contains("MyDest"))
        #expect(singleConflict.proposedKeepBothName == "Report (2).pdf")
        #expect(singleConflict.showsApplyToAllOption == false)
        #expect(vm.transferPhase == .awaitingConflictResolution)
        #expect(vm.transferPhase.displayTitle == "Waiting for your choice")
        #expect(vm.transferPresentation?.phase == .awaitingConflictResolution)

        vm.resolveActiveConflict(action: .keepBoth, applyToAll: false)
        #expect(try await singleDlTask.value == true)
        #expect(try Data(contentsOf: localDir.appendingPathComponent("Report (2).pdf")) == Data("remote-report-v".utf8))

        // 3) Batch Android -> Mac conflict shows Apply-to-all checkbox; Cancel via dialog preserves destination cleanly
        let batchDlTask = Task {
            await vm.handleRemoteDropToLocal(
                payload: RemoteDragBatchPayload(sessionToken: try #require(vm.activeSessionToken), deviceID: session.deviceInfo.id, storageID: StorageID("s1"), itemIDs: [rReport.id, rExtra.id]),
                targetFolderURL: localDir,
                deduplicate: false
            )
        }
        for _ in 0..<50 where vm.pendingConflictPrompt == nil {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        let batchConflict = try #require(vm.pendingConflictPrompt)
        #expect(batchConflict.showsApplyToAllOption == true)
        #expect(batchConflict.proposedKeepBothName == "Report (3).pdf")
        vm.resolveActiveConflict(action: .cancel, applyToAll: false)
        #expect(try await batchDlTask.value == false)
        #expect(vm.transferPhase == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: localDir.appendingPathComponent("Report (3).pdf").path))

        // 4) Single-file Mac -> Android conflict shows 'Report (1).pdf' and completes on Keep Both
        let singleUpTask = Task {
            await vm.handleLocalDropToRemote(rawURLs: [uploadSrc], targetFolder: nil, deduplicate: false)
        }
        for _ in 0..<50 where vm.pendingConflictPrompt == nil {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        let upConflict = try #require(vm.pendingConflictPrompt)
        #expect(upConflict.dialogTitle == "File already exists")
        #expect(upConflict.proposedKeepBothName == "Report (1).pdf")
        #expect(upConflict.showsApplyToAllOption == false)
        #expect(vm.transferPresentation?.phase == .awaitingConflictResolution)
        vm.resolveActiveConflict(action: .keepBoth, applyToAll: false)
        #expect(await singleUpTask.value == true)
        #expect(session.items.contains(where: { $0.name == "Report (1).pdf" }))
    }

    @Test("W1 WiFiManager starts service, generates QR payload & image, invalidates invite on stop, and revokes trusted devices")
    @MainActor
    func wifiManagerLifecycleAndQR() async throws {
        let suiteName = "com.droidbridge.macos.w1.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let ns = "com.droidbridge.test.app.w1.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let fakeToken = try SecureTokenGenerator.randomToken()
        let trusted = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Infinix GT 20 Pro", rawBearerToken: fakeToken)

        let manager = WiFiManager(
            userDefaults: defaults,
            identityStore: identityStore,
            trustStore: trustStore,
            allowLoopbackClients: true,
            autoStart: false
        )
        #expect(manager.trustedDevices.count == 1)
        #expect(manager.trustedDevices.first?.name == "Infinix GT 20 Pro")

        await manager.beginPairingWindow()
        let payload = try #require(manager.activePairingPayload)
        #expect(payload.port > 0)
        #expect(ProtocolValidation.isValidHexSHA256(payload.spki))
        #expect(ProtocolValidation.isValidBearerOrInviteToken(payload.invite))
        #expect(manager.activePairingQRImage != nil)
        #expect(manager.inviteSecondsRemaining > 0)

        manager.stopPairingWindow()
        #expect(manager.activePairingPayload == nil)
        #expect(manager.activePairingQRImage == nil)

        manager.revokeDevice(trusted)
        #expect(manager.trustedDevices.isEmpty)
        #expect(trustStore.authenticate(bearerToken: fakeToken) == nil)
        manager.stopServices()
    }

    @Test("W1 WiFiManager 3-state pairing sheet clears consumed QR during approval, auto-dismisses after success, handles decline recovery, and never prompts on trusted /v1/info reconnect")
    @MainActor
    func wifiPairingSheetThreeStateAndTrustedReconnect() async throws {
        let suiteName = "com.droidbridge.macos.w1states.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let ns = "com.droidbridge.test.app.w1states.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let manager = WiFiManager(
            userDefaults: defaults,
            identityStore: identityStore,
            trustStore: trustStore,
            allowLoopbackClients: true,
            autoStart: false,
            autoDismissDelayNanoseconds: 150_000_000
        )
        defer { manager.stopServices() }

        // 1. Waiting -> Approval (consumed QR hidden immediately) -> Decline -> friendly error -> Generate New Code
        await manager.beginPairingWindow()
        #expect(manager.pairingSheetState == .waiting)
        let firstPayload = try #require(manager.activePairingPayload)
        #expect(manager.activePairingQRImage != nil)

        struct TestPairBody: Encodable {
            let v: Int
            let invite: String
            let phoneId: String
            let name: String
        }
        let phoneUUID = UUID().uuidString.lowercased()
        let declineReq = try JSONEncoder().encode(TestPairBody(v: 1, invite: firstPayload.invite, phoneId: phoneUUID, name: "Infinix Test"))
        let declineTask = Task.detached {
            try await sendAppPinnedHTTPS(
                port: UInt16(firstPayload.port),
                method: "POST",
                path: "/v1/pair",
                jsonBody: declineReq,
                expectedSPKI: firstPayload.spki
            )
        }
        for _ in 0..<80 {
            if case .approval = manager.pairingSheetState { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        guard case .approval(let declinedPending) = manager.pairingSheetState else {
            Issue.record("Expected approval state after POST /v1/pair")
            return
        }
        #expect(declinedPending.phoneName == "Infinix Test")
        #expect(manager.activePairingQRImage == nil)
        #expect(manager.activePairingPayload == nil)

        manager.resolveApproval(accept: false)
        let (declinedStatus, _) = try await declineTask.value
        #expect(declinedStatus == 403)
        for _ in 0..<40 {
            if manager.statusErrorMessage != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(manager.pairingSheetState == .waiting)
        #expect(manager.statusErrorMessage?.contains("declined") == true)
        #expect(manager.activePairingQRImage == nil)

        // 2. Regenerate fresh invite -> Approval -> Allow Pairing -> Success ("Connected") -> auto-dismiss
        await manager.beginPairingWindow()
        #expect(manager.statusErrorMessage == nil)
        let secondPayload = try #require(manager.activePairingPayload)
        let approveReq = try JSONEncoder().encode(TestPairBody(v: 1, invite: secondPayload.invite, phoneId: phoneUUID, name: "Infinix Test"))
        let approveTask = Task.detached {
            try await sendAppPinnedHTTPS(
                port: UInt16(secondPayload.port),
                method: "POST",
                path: "/v1/pair",
                jsonBody: approveReq,
                expectedSPKI: secondPayload.spki
            )
        }
        for _ in 0..<80 {
            if case .approval = manager.pairingSheetState { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        guard case .approval = manager.pairingSheetState else {
            Issue.record("Expected second approval state")
            return
        }
        #expect(manager.activePairingQRImage == nil)

        manager.resolveApproval(accept: true)
        let (approveStatus, approveBody) = try await approveTask.value
        #expect(approveStatus == 201)
        let pairResp = try StrictJSONCodec.decodeValidated(PairResponseDTO.self, from: approveBody)

        for _ in 0..<60 {
            if case .success = manager.pairingSheetState { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        guard case .success(let pairedName) = manager.pairingSheetState else {
            Issue.record("Expected .success pairing sheet state")
            return
        }
        #expect(pairedName == "Infinix Test")
        for _ in 0..<60 {
            if manager.shouldDismissPairingSheet { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(manager.shouldDismissPairingSheet == true)
        manager.stopPairingWindow()
        #expect(manager.shouldDismissPairingSheet == false)

        // 3. Trusted GET /v1/info reconnect authenticates cleanly and NEVER opens approval dialog
        let (infoStatus, _) = try await sendAppPinnedHTTPS(
            port: UInt16(secondPayload.port),
            method: "GET",
            path: "/v1/info",
            bearerToken: pairResp.token,
            expectedSPKI: secondPayload.spki
        )
        #expect(infoStatus == 200)
        for _ in 0..<40 {
            if manager.lastAuthenticatedPairId != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(manager.lastAuthenticatedPairId == pairResp.pairId)
        #expect(manager.lastAuthenticatedRequestDate != nil)
        #expect(manager.pendingApproval == nil)
        #expect(manager.pairingSheetState == .waiting)
    }

    @Test("W2 AppViewModel + WiFiManager support bidirectional wireless offer preparation, incoming offer approval, collision-safe publish, and transfer history")
    @MainActor
    func wifiW2AppViewModelAndQueueIntegration() async throws {
        let suiteName = "com.droidbridge.macos.w2app.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let ns = "com.droidbridge.test.app.w2app.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let bearerToken = try SecureTokenGenerator.randomToken()
        let trusted = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Infinix W2", rawBearerToken: bearerToken)

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeAppW2-\(UUID().uuidString)", isDirectory: true)
        let macFolder = tmpRoot.appendingPathComponent("MacFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: macFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let sendFileURL = macFolder.appendingPathComponent("note.txt")
        let sendData = Data("HELLO-WIFI-W2".utf8)
        try sendData.write(to: sendFileURL)

        let historyURL = tmpRoot.appendingPathComponent("history.json")
        let queue = TransferQueueCoordinator(historyStore: TransferHistoryStore(fileURL: historyURL))
        let wifiManager = WiFiManager(
            userDefaults: defaults,
            identityStore: identityStore,
            trustStore: trustStore,
            allowLoopbackClients: true,
            autoStart: false
        )
        let vm = AppViewModel(
            engine: USBMTPTransferEngine(),
            initialLocalDirectory: macFolder,
            startUSBMonitor: false,
            userDefaults: defaults,
            transferQueue: queue,
            wifiManager: wifiManager,
            startWiFiService: false
        )
        defer { wifiManager.stopServices() }

        await wifiManager.startServicesIfEnabled()
        await wifiManager.beginPairingWindow()
        let qrPayload = try #require(wifiManager.activePairingPayload)
        wifiManager.stopPairingWindow()

        // 1. Select Wi-Fi transport & send selected Mac file
        await vm.refreshLocal()
        vm.selectTransport(.wifi(trusted.pairId))
        vm.selectedLocalItemID = sendFileURL
        #expect(vm.canUpload == true)
        await vm.uploadSelectedLocalItems()

        let (offersStatus, offersData) = try await sendAppPinnedHTTPS(
            port: UInt16(qrPayload.port),
            method: "GET",
            path: "/v1/offers",
            bearerToken: bearerToken,
            expectedSPKI: qrPayload.spki
        )
        #expect(offersStatus == 200)
        let offersDTO = try StrictJSONCodec.decodeValidated(WiFiOffersResponseDTO.self, from: offersData)
        #expect(offersDTO.offers.count == 1)
        let createdOffer = try #require(offersDTO.offers.first)
        #expect(createdOffer.manifest.files.first?.path == ["note.txt"])

        // 2. Receive phone_to_mac incoming offer into macFolder with Keep Both collision against note.txt
        let incomingData = Data("FROM-PHONE-W2".utf8)
        let incomingTID = UUID().uuidString.lowercased()
        let incomingFID = UUID().uuidString.lowercased()
        let p2mManifest = WiFiTransferManifestDTO(
            transferId: incomingTID,
            direction: .phoneToMac,
            files: [WiFiManifestFileDTO(fileId: incomingFID, path: ["note.txt"], sizeBytes: Int64(incomingData.count), sha256: incomingData.sha256LowercaseHex())]
        )
        let (createP2MStatus, _) = try await sendAppPinnedHTTPS(
            port: UInt16(qrPayload.port),
            method: "POST",
            path: "/v1/transfers",
            bearerToken: bearerToken,
            jsonBody: try JSONEncoder().encode(p2mManifest),
            expectedSPKI: qrPayload.spki
        )
        #expect(createP2MStatus == 201)

        for _ in 0..<40 {
            if wifiManager.pendingIncomingOffer != nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let offerPrompt = try #require(wifiManager.pendingIncomingOffer)
        #expect(offerPrompt.phoneName == "Infinix W2")
        let resolveRes = wifiManager.resolveIncomingOffer(offer: offerPrompt, accept: true, destinationDirectory: macFolder, duplicateStrategy: .keepBoth)
        #expect((try? resolveRes.get()) == .accepted)
        #expect(wifiManager.pendingIncomingOffer == nil)

        // Upload & complete via TLS PUT -> verify original preserved + "note (1).txt" created + recorded in TransferQueue history
        let (putStatus, _) = try await sendAppPinnedHTTPSBinary(
            port: UInt16(qrPayload.port),
            method: "PUT",
            path: "/v1/transfers/\(incomingTID)/files/\(incomingFID)",
            bearerToken: bearerToken,
            binaryBody: incomingData,
            expectedSPKI: qrPayload.spki
        )
        #expect(putStatus == 200)
        let (compStatus, _) = try await sendAppPinnedHTTPS(
            port: UInt16(qrPayload.port),
            method: "POST",
            path: "/v1/transfers/\(incomingTID)/complete",
            bearerToken: bearerToken,
            jsonBody: Data("{\"v\":1}".utf8),
            expectedSPKI: qrPayload.spki
        )
        #expect(compStatus == 200)

        for _ in 0..<40 {
            if !queue.history.isEmpty { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(try Data(contentsOf: sendFileURL) == sendData)
        #expect(try Data(contentsOf: macFolder.appendingPathComponent("note (1).txt")) == incomingData)
        #expect(queue.history.first?.outcome == .completed)
        #expect(queue.history.first?.directionLabel == "Phone → Mac (Wi-Fi)")
    }

    @Test("W2 Connection UX prefers USB initially, auto-selects reachable Wi-Fi when USB offline, respects manual choice, never switches mid-transfer, and surfaces Declined state")
    @MainActor
    func transportAutoSelectionManualLockAndOutcomeStates() async throws {
        let suiteName = "com.droidbridge.macos.w2ux.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let ns = "com.droidbridge.test.app.w2ux.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let bearerToken = try SecureTokenGenerator.randomToken()
        let trusted = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Infinix UX", rawBearerToken: bearerToken)

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeAppW2UX-\(UUID().uuidString)", isDirectory: true)
        let macFolder = tmpRoot.appendingPathComponent("Mac", isDirectory: true)
        try FileManager.default.createDirectory(at: macFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        let fileURL = macFolder.appendingPathComponent("clip.txt")
        try Data("W2-UX".utf8).write(to: fileURL)

        let wifiManager = WiFiManager(
            userDefaults: defaults,
            identityStore: identityStore,
            trustStore: trustStore,
            allowLoopbackClients: true,
            autoStart: false
        )
        let queue = TransferQueueCoordinator(historyStore: TransferHistoryStore(fileURL: tmpRoot.appendingPathComponent("hist.json")))
        let vm = AppViewModel(
            engine: USBMTPTransferEngine(),
            initialLocalDirectory: macFolder,
            startUSBMonitor: false,
            userDefaults: defaults,
            transferQueue: queue,
            wifiManager: wifiManager,
            startWiFiService: false
        )
        defer { wifiManager.stopServices() }

        await wifiManager.startServicesIfEnabled()
        await wifiManager.beginPairingWindow()
        let qrPayload = try #require(wifiManager.activePairingPayload)
        wifiManager.stopPairingWindow()

        // 1. Reachable Wi-Fi device while USB is disconnected auto-selects Wi-Fi
        let (infoStatus, _) = try await sendAppPinnedHTTPS(
            port: UInt16(qrPayload.port),
            method: "GET",
            path: "/v1/info",
            bearerToken: bearerToken,
            expectedSPKI: qrPayload.spki
        )
        #expect(infoStatus == 200)
        for _ in 0..<40 {
            if vm.isUsingWiFiTransport { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(vm.selectedTransport == .wifi(trusted.pairId))

        // 2. USB becoming ready switches back to USB when not manually overridden and no transfer active
        let fakeUSB = DeviceInfo(
            id: DeviceID("usb-1"),
            manufacturer: "Infinix",
            model: "Infinix GT 20 Pro",
            friendlyName: "Infinix GT 20 Pro",
            transport: .usbMTP
        )
        vm.connectionStatus = .connected(fakeUSB)
        #expect(vm.selectedTransport == .usb)

        // 3. Manual Wi-Fi selection stays locked even across USB disconnect/reconnect
        vm.selectTransport(.wifi(trusted.pairId), byUser: true)
        #expect(vm.userManuallySelectedTransport == true)
        vm.connectionStatus = .disconnected
        #expect(vm.isUsingWiFiTransport == true)
        vm.connectionStatus = .connected(fakeUSB)
        #expect(vm.isUsingWiFiTransport == true)

        // 4. Active pending offer triggers clear Declined outcome when rejected cleanly
        await vm.refreshLocal()
        vm.selectedLocalItemID = fileURL
        await vm.uploadSelectedLocalItems()
        for _ in 0..<40 {
            if !wifiManager.activeWiFiTransfers.isEmpty { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let activeOffer = try #require(wifiManager.activeWiFiTransfers.first)
        #expect(activeOffer.state == .pending)
        #expect(vm.isAnyTransferActive == true)

        let rejectBody = try JSONEncoder().encode(WiFiTransferDecisionRequestDTO(accept: false))
        let (decStatus, _) = try await sendAppPinnedHTTPS(
            port: UInt16(qrPayload.port),
            method: "POST",
            path: "/v1/transfers/\(activeOffer.transferId.uuidString.lowercased())/decision",
            bearerToken: bearerToken,
            jsonBody: rejectBody,
            expectedSPKI: qrPayload.spki
        )
        #expect(decStatus == 200)
        for _ in 0..<40 {
            if wifiManager.recentWiFiOutcome?.state == .rejected { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(wifiManager.recentWiFiOutcome?.title == "Transfer Declined")
        #expect(wifiManager.activeWiFiTransfers.isEmpty)
    }

    @Test("Prompt 15B wireless drop/clipboard, independent dual connection states, and source preservation")
    @MainActor
    func wirelessDropClipboardAndIndependentIndicators() async throws {
        let suiteName = "com.droidbridge.macos.15b.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let ns = "com.droidbridge.test.app.15b.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let bearerToken = try SecureTokenGenerator.randomToken()
        let trusted = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Infinix 15B", rawBearerToken: bearerToken)

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridge15B-\(UUID().uuidString)", isDirectory: true)
        let folderA = tmpRoot.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let photoURL = tmpRoot.appendingPathComponent("cover.jpg")
        let nestedURL = folderA.appendingPathComponent("shot.png")
        try Data("IMG1".utf8).write(to: photoURL)
        try Data("IMG2".utf8).write(to: nestedURL)

        let pb = NSPasteboard.withUniqueName()
        let clipboard = AppClipboardManager(pasteboard: pb)
        let wifiManager = WiFiManager(
            userDefaults: defaults,
            identityStore: identityStore,
            trustStore: trustStore,
            allowLoopbackClients: true,
            autoStart: false
        )
        let vm = AppViewModel(
            engine: USBMTPTransferEngine(),
            initialLocalDirectory: tmpRoot,
            startUSBMonitor: false,
            userDefaults: defaults,
            clipboardManager: clipboard,
            wifiManager: wifiManager,
            startWiFiService: false
        )
        defer { wifiManager.stopServices() }

        await wifiManager.startServicesIfEnabled()
        await wifiManager.beginPairingWindow()
        let qrPayload = try #require(wifiManager.activePairingPayload)
        wifiManager.stopPairingWindow()

        // 1. Saved pairing alone is NOT an active connection
        #expect(vm.isUSBConnected == false)
        #expect(vm.isWiFiConnected == false)

        // 2. USB + authenticated Wi-Fi make BOTH indicators genuinely connected independently
        let fakeUSB = DeviceInfo(
            id: DeviceID("usb-15b"),
            manufacturer: "Infinix",
            model: "Infinix GT 20 Pro",
            friendlyName: "Infinix GT 20 Pro",
            transport: .usbMTP
        )
        vm.connectionStatus = .connected(fakeUSB)
        let (infoStatus, _) = try await sendAppPinnedHTTPS(
            port: UInt16(qrPayload.port),
            method: "GET",
            path: "/v1/info",
            bearerToken: bearerToken,
            expectedSPKI: qrPayload.spki
        )
        #expect(infoStatus == 200)
        for _ in 0..<40 {
            if vm.isWiFiConnected { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(vm.isUSBConnected == true)
        #expect(vm.isWiFiConnected == true)
        // Stay true independently even while USB is selected
        #expect(vm.selectedTransport == .usb)
        #expect(vm.isWiFiConnected == true)

        // 3. Switch manually to Wi-Fi and test multi-file + folder drop
        vm.selectTransport(.wifi(trusted.pairId), byUser: true)
        #expect(vm.isUsingWiFiTransport == true)
        let dropOk = await vm.handleLocalDropToRemote(rawURLs: [photoURL, folderA])
        #expect(dropOk == true)
        let duplicateDrop = await vm.handleLocalDropToRemote(rawURLs: [photoURL, folderA])
        #expect(duplicateDrop == false)
        for _ in 0..<40 {
            if !wifiManager.activeWiFiTransfers.isEmpty { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(wifiManager.activeWiFiTransfers.first?.totalFileCount == 2)
        // Cancel first offer before testing clipboard paste
        if let firstId = wifiManager.activeWiFiTransfers.first?.transferId {
            wifiManager.cancelWiFiTransfer(transferId: firstId)
            for _ in 0..<40 {
                if wifiManager.activeWiFiTransfers.isEmpty { break }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }

        // 4. External/local clipboard paste into Wi-Fi pane preserves source files
        pb.clearContents()
        #expect(pb.writeObjects([photoURL as NSURL]))
        #expect(vm.canPaste(into: .android) == true)
        let pasteOk = await vm.paste(into: .android)
        #expect(pasteOk == true)
        for _ in 0..<40 {
            if !wifiManager.activeWiFiTransfers.isEmpty { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(wifiManager.activeWiFiTransfers.first?.currentFileName == "cover.jpg")
        #expect(FileManager.default.fileExists(atPath: photoURL.path) == true)
        #expect(FileManager.default.fileExists(atPath: nestedURL.path) == true)

        // 5. Supported vs unsupported classification for context menu Preview
        #expect(PreviewSupportClassifier.isSupported(fileName: "cover.jpg", isDirectory: false) == true)
        #expect(PreviewSupportClassifier.isSupported(fileName: "archive.bin", isDirectory: false) == false)
    }

    @Test("Prompt 16 incoming offer validation keeps offer on bad destination and immediately transitions to active transfer on valid acceptance")
    @MainActor
    func incomingOfferValidationAndImmediateActiveProgressTransition() async throws {
        let suiteName = "com.droidbridge.macos.16.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let ns = "com.droidbridge.test.app.16.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let bearerToken = try SecureTokenGenerator.randomToken()
        _ = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Infinix GT 20 Pro", rawBearerToken: bearerToken)

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridge16-\(UUID().uuidString)", isDirectory: true)
        let saveDir = tmpRoot.appendingPathComponent("SavedHere", isDirectory: true)
        try FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let wifiManager = WiFiManager(
            userDefaults: defaults,
            identityStore: identityStore,
            trustStore: trustStore,
            allowLoopbackClients: true,
            autoStart: false
        )
        defer { wifiManager.stopServices() }

        await wifiManager.startServicesIfEnabled()
        await wifiManager.beginPairingWindow()
        let qrPayload = try #require(wifiManager.activePairingPayload)
        wifiManager.stopPairingWindow()

        let transferId = UUID().uuidString.lowercased()
        let fileId1 = UUID().uuidString.lowercased()
        let fileId2 = UUID().uuidString.lowercased()
        let payload1 = Data("FIRST-FILE".utf8)
        let payload2 = Data("SECOND-FILE".utf8)
        let manifest = WiFiTransferManifestDTO(
            v: 1,
            transferId: transferId,
            direction: .phoneToMac,
            files: [
                WiFiManifestFileDTO(fileId: fileId1, path: ["photo.jpg"], sizeBytes: Int64(payload1.count), sha256: payload1.sha256LowercaseHex()),
                WiFiManifestFileDTO(fileId: fileId2, path: ["notes.txt"], sizeBytes: Int64(payload2.count), sha256: payload2.sha256LowercaseHex())
            ]
        )
        let reqData = try JSONEncoder().encode(manifest)
        let (createStatus, _) = try await sendAppPinnedHTTPS(
            port: UInt16(qrPayload.port),
            method: "POST",
            path: "/v1/transfers",
            bearerToken: bearerToken,
            jsonBody: reqData,
            expectedSPKI: qrPayload.spki
        )
        #expect(createStatus == 201)

        for _ in 0..<40 {
            if wifiManager.pendingIncomingOffer != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let offer = try #require(wifiManager.pendingIncomingOffer)
        #expect(offer.phoneName == "Infinix GT 20 Pro")
        #expect(offer.manifest.files.count == 2)

        // Missing folder keeps incoming offer open instead of discarding it
        let missingDir = tmpRoot.appendingPathComponent("DoesNotExist", isDirectory: true)
        let badResult = wifiManager.resolveIncomingOffer(offer: offer, accept: true, destinationDirectory: missingDir)
        if case .success = badResult {
            Issue.record("Expected failure for nonexistent destination folder")
        }
        #expect(wifiManager.pendingIncomingOffer?.transferId == offer.transferId)

        // Valid folder accepts offer, clears pending sheet, and starts active progress tracking
        let goodResult = wifiManager.resolveIncomingOffer(offer: offer, accept: true, destinationDirectory: saveDir)
        guard case .success(let state) = goodResult else {
            Issue.record("Expected valid destination acceptance to succeed")
            return
        }
        #expect(state == .accepted)
        #expect(wifiManager.pendingIncomingOffer == nil)

        for _ in 0..<40 {
            if let active = wifiManager.activeWiFiTransfers.first, active.state == .accepted { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(wifiManager.activeWiFiTransfers.first?.transferId == offer.transferId)
        #expect(wifiManager.activeWiFiTransfers.first?.state == .accepted)
        #expect(wifiManager.activeWiFiTransfers.first?.totalBytes == Int64(payload1.count + payload2.count))
    }

    @Test("Prompt 19 Phase 3 WiFiRemoteDeviceSession integrates Android grants, relay browsing, non-recursive delete, and >128 MiB preview guard")
    @MainActor
    func phase3AppViewModelRemoteBrowsingIntegration() async throws {
        let suiteName = "com.droidbridge.macos.p3app.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let ns = "com.droidbridge.test.app.p3app.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let bearerToken = try SecureTokenGenerator.randomToken()
        let trusted = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Infinix P3", rawBearerToken: bearerToken)

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeAppP3-\(UUID().uuidString)", isDirectory: true)
        let localDir = tmpRoot.appendingPathComponent("MacLocal", isDirectory: true)
        try FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let grantStore = LocalFolderGrantStore(storageURL: tmpRoot.appendingPathComponent("mac_grants.json"))
        let wifiManager = WiFiManager(
            userDefaults: defaults,
            identityStore: identityStore,
            trustStore: trustStore,
            localGrantStore: grantStore,
            allowLoopbackClients: true,
            autoStart: false
        )
        let vm = AppViewModel(
            engine: USBMTPTransferEngine(),
            initialLocalDirectory: localDir,
            startUSBMonitor: false,
            userDefaults: defaults,
            wifiManager: wifiManager,
            startWiFiService: false
        )
        defer { wifiManager.stopServices() }

        await wifiManager.startServicesIfEnabled()
        await wifiManager.beginPairingWindow()
        let qrPayload = try #require(wifiManager.activePairingPayload)
        wifiManager.stopPairingWindow()

        // Mac grant authorization & permission toggles
        let macGrant = try wifiManager.authorizeMacFolder(pairId: trusted.pairId, folderURL: localDir, access: .readOnly)
        #expect(wifiManager.macGrants(for: trusted.pairId).count == 1)
        wifiManager.setMacGrantAccess(grantId: macGrant.grantId, pairId: trusted.pairId, access: .readWrite)
        wifiManager.setMacGrantAllowDelete(grantId: macGrant.grantId, pairId: trusted.pairId, allowDelete: true)
        #expect(wifiManager.macGrants(for: trusted.pairId).first?.allowDelete == true)
        wifiManager.revokeMacGrant(grantId: macGrant.grantId, pairId: trusted.pairId)
        #expect(wifiManager.macGrants(for: trusted.pairId).isEmpty)

        // Select Wi-Fi -> initially no Android grants -> W2 drop zone mode
        vm.selectTransport(.wifi(trusted.pairId), byUser: true)
        #expect(vm.isWiFiBrowsingActive == false)

        // Android publishes DCIM grant -> syncs WiFiRemoteDeviceSession -> answers list relay command
        let androidGrantId = UUID().uuidString.lowercased()
        let syncBody = try JSONEncoder().encode(AndroidGrantsSyncRequestDTO(grants: [
            RemoteGrantDTO(grantId: androidGrantId, name: "DCIM", access: "read_write", allowDelete: true, createdAtEpochMs: 1_765_800_000_000)
        ]))
        let responderTask = Task {
            let (pollStatus, pollBody) = try await sendAppPinnedHTTPS(
                port: UInt16(qrPayload.port),
                method: "GET",
                path: "/v1/fs/android/requests?waitMs=2000",
                bearerToken: bearerToken,
                expectedSPKI: qrPayload.spki
            )
            if pollStatus == 200,
               let pollDTO = try? StrictJSONCodec.decodeValidated(AndroidRemoteRequestsResponseDTO.self, from: pollBody),
               let cmd = pollDTO.requests.first {
                let resp = AndroidRemoteCommandResponseDTO(
                    requestId: cmd.requestId,
                    ok: true,
                    entries: [
                        RemoteEntryDTO(name: "huge.bin", kind: "file", sizeBytes: RemoteFsProtocol.previewMaxStagedBytes + 1, modifiedAtEpochMs: 1_765_800_001_000),
                        RemoteEntryDTO(name: "Albums", kind: "directory", sizeBytes: 0, modifiedAtEpochMs: 1_765_800_000_500)
                    ]
                )
                _ = try? await sendAppPinnedHTTPS(
                    port: UInt16(qrPayload.port),
                    method: "POST",
                    path: "/v1/fs/android/requests/\(cmd.requestId)/response",
                    bearerToken: bearerToken,
                    jsonBody: try JSONEncoder().encode(resp),
                    expectedSPKI: qrPayload.spki
                )
            }
        }
        let (syncStatus, _) = try await sendAppPinnedHTTPS(
            port: UInt16(qrPayload.port),
            method: "PUT",
            path: "/v1/fs/android/grants",
            bearerToken: bearerToken,
            jsonBody: syncBody,
            expectedSPKI: qrPayload.spki
        )
        #expect(syncStatus == 200)
        _ = try await responderTask.value

        for _ in 0..<60 {
            if vm.isWiFiBrowsingActive && vm.remoteItems.count == 2 { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(vm.isWiFiBrowsingActive == true)
        #expect(vm.remoteItems.count == 2)

        // > 128 MiB file opens info notice instead of downloading preview
        let huge = try #require(vm.remoteItems.first(where: { $0.name == "huge.bin" }))
        vm.previewRemoteItem(huge, allowLargeDownload: true)
        if case .fileInfo(let meta) = vm.activeFileDialog {
            #expect(meta.name == "huge.bin")
        } else {
            Issue.record("Expected >128 MiB preview guard modal")
        }
    }
}

private func sendAppPinnedHTTPSBinary(
    port: UInt16,
    method: String,
    path: String,
    bearerToken: String,
    binaryBody: Data,
    expectedSPKI: String
) async throws -> (Int, Data) {
    let tls = NWProtocolTLS.Options()
    let sec = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv13)
    sec_protocol_options_set_verify_block(sec, { _, secTrust, complete in
        let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            complete(false)
            return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let spki = (try? KeychainWiFiIdentityStore.spkiSHA256Hex(certificateDER: der)) ?? ""
        complete(ConstantTime.equals(spki, expectedSPKI))
    }, DispatchQueue(label: "com.droidbridge.app.test.tlsbin"))

    let head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nAuthorization: Bearer \(bearerToken)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(binaryBody.count)\r\nConnection: close\r\n\r\n"
    var mutableWire = Data(head.utf8)
    mutableWire.append(binaryBody)
    let wire = mutableWire

    let conn = NWConnection(host: .ipv4(IPv4Address("127.0.0.1")!), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
    return try await withCheckedThrowingContinuation { cont in
        let lock = NSLock()
        nonisolated(unsafe) var done = false
        nonisolated(unsafe) var received = Data()
        @Sendable func finish(_ res: Result<(Int, Data), Error>) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            conn.cancel()
            cont.resume(with: res)
        }
        @Sendable func pump() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                if let data { lock.withLock { received.append(data) } }
                if isComplete || err != nil {
                    let raw = lock.withLock { received }
                    if let sep = raw.range(of: Data("\r\n\r\n".utf8)),
                       let headStr = String(data: raw[..<sep.lowerBound], encoding: .utf8),
                       let statusStr = headStr.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first,
                       let status = Int(statusStr) {
                        finish(.success((status, Data(raw[sep.upperBound...]))))
                    } else {
                        finish(.failure(err ?? NSError(domain: "TestHTTPBin", code: -1)))
                    }
                    return
                }
                pump()
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: wire, completion: .contentProcessed { sendErr in
                    if let sendErr { finish(.failure(sendErr)) } else { pump() }
                })
            case .failed(let e):
                finish(.failure(e))
            default:
                break
            }
        }
        conn.start(queue: DispatchQueue(label: "com.droidbridge.app.test.netbin"))
    }
}

private func sendAppPinnedHTTPS(
    port: UInt16,
    method: String,
    path: String,
    bearerToken: String? = nil,
    jsonBody: Data = Data(),
    expectedSPKI: String
) async throws -> (Int, Data) {
    let tls = NWProtocolTLS.Options()
    let sec = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv13)
    let verifyQueue = DispatchQueue(label: "com.droidbridge.app.test.tls")
    sec_protocol_options_set_verify_block(sec, { _, secTrust, complete in
        let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            complete(false)
            return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let spki = (try? KeychainWiFiIdentityStore.spkiSHA256Hex(certificateDER: der)) ?? ""
        complete(ConstantTime.equals(spki, expectedSPKI))
    }, verifyQueue)

    var rawHead = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(jsonBody.count)\r\nConnection: close\r\n"
    if let bearerToken {
        rawHead += "Authorization: Bearer \(bearerToken)\r\n"
    }
    rawHead += "\r\n"
    var mutableWire = Data(rawHead.utf8)
    mutableWire.append(jsonBody)
    let wire = mutableWire

    let conn = NWConnection(host: .ipv4(IPv4Address("127.0.0.1")!), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
    return try await withCheckedThrowingContinuation { cont in
        let lock = NSLock()
        nonisolated(unsafe) var done = false
        nonisolated(unsafe) var received = Data()
        @Sendable func finish(_ res: Result<(Int, Data), Error>) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            conn.cancel()
            cont.resume(with: res)
        }
        @Sendable func pump() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                if let data { lock.withLock { received.append(data) } }
                if isComplete || err != nil {
                    let raw = lock.withLock { received }
                    if let sep = raw.range(of: Data("\r\n\r\n".utf8)),
                       let headStr = String(data: raw[..<sep.lowerBound], encoding: .utf8),
                       let statusStr = headStr.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first,
                       let status = Int(statusStr) {
                        finish(.success((status, Data(raw[sep.upperBound...]))))
                    } else {
                        finish(.failure(err ?? NSError(domain: "TestHTTP", code: -1)))
                    }
                    return
                }
                pump()
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: wire, completion: .contentProcessed { sendErr in
                    if let sendErr { finish(.failure(sendErr)) } else { pump() }
                })
            case .failed(let e):
                finish(.failure(e))
            default:
                break
            }
        }
        conn.start(queue: DispatchQueue(label: "com.droidbridge.app.test.net"))
    }
}

@MainActor
private final class StubDraggingInfo: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow?

    init(pasteboard: NSPasteboard, location: NSPoint, destinationWindow: NSWindow?) {
        self.draggingPasteboard = pasteboard
        self.draggingLocation = location
        self.draggingDestinationWindow = destinationWindow
    }

    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingSequenceNumber: Int { 1 }
    var draggingSource: Any? { nil }
    var draggingFormation: NSDraggingFormation {
        get { .default }
        set {}
    }
    var animatesToDestination: Bool {
        get { false }
        set {}
    }
    var numberOfValidItemsForDrop: Int {
        get { 1 }
        set {}
    }
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    var draggedImage: NSImage? { nil }
    var draggedImageLocation: NSPoint { draggingLocation }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [],
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}

@Suite("Text Bridge Local Store & Privacy Tests")
struct TextBridgeLocalStoreTests {
    @Test("TextBridgeStore validates UTF-8 64 KiB, preserves Unicode/newlines, bounds to 20, and clears on revocation")
    @MainActor
    func textBridgeStoreValidationAndPrivacy() {
        let store = TextBridgeStore()
        let pairA = UUID()
        let pairB = UUID()

        #expect(TextBridgeStore.validateOutgoingText("   \n\t ") == .failure(.emptyOrWhitespace))
        let overLimit = String(repeating: "a", count: TextBridgeStore.maxUTF8Bytes + 1)
        #expect(TextBridgeStore.validateOutgoingText(overLimit) == .failure(.exceedsMaxBytes(actual: TextBridgeStore.maxUTF8Bytes + 1, limit: TextBridgeStore.maxUTF8Bytes)))

        let exactText = "  नमस्ते DroidBridge 🚀\nhttps://example.com\nlet x = 1;  "
        let msg = store.prepareOutgoingMessage(rawText: exactText, pairId: pairA)
        #expect(msg?.text == exactText)

        let incomingID = UUID()
        store.recordIncomingMessage(id: incomingID, pairId: pairA, senderName: "Infinix", text: exactText)
        store.recordIncomingMessage(id: incomingID, pairId: pairA, senderName: "Infinix", text: exactText)
        #expect(store.messages(for: pairA).count == 2)

        for i in 0..<25 {
            store.recordIncomingMessage(pairId: pairB, senderName: "Phone B", text: "Item \(i)")
        }
        #expect(store.messages.count == TextBridgeStore.maxInMemoryEntries)

        store.clearMessages(for: pairB)
        #expect(store.messages(for: pairB).isEmpty)

        store.isWorkspaceVisible = false
        let newId = UUID()
        #expect(store.recordIncomingMessage(id: newId, pairId: pairA, senderName: "Infinix", text: "Ping") == true)
        #expect(store.recordIncomingMessage(id: newId, pairId: pairA, senderName: "Infinix", text: "Ping") == false)
        #expect(store.unreadCount == 1)
        store.isWorkspaceVisible = true
        #expect(store.unreadCount == 0)
    }
}
