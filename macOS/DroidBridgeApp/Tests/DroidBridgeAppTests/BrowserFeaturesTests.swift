import AppKit
import DroidBridgeTransfer
import Foundation
import Testing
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
        let data = lock.withLock { downloadPayloadByID[itemID] ?? Data("file-bytes".utf8) }
        try data.write(to: localURL)
        return localURL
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
        return try lock.withLock {
            if collisionPolicy == .fail && items.contains(where: { $0.parentID == parent && $0.name == name }) {
                throw TransferError.destinationAlreadyExists(name)
            }
            let created = RemoteItem(
                id: RemoteItemID("up:\(UUID().uuidString)"),
                storageID: storageID,
                parentID: parent,
                name: name,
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

        try await Task.sleep(nanoseconds: 250_000_000)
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

        // Mac -> Mac collision fails safely without overwriting
        #expect(await vm.paste(into: .mac) == false)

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
}
