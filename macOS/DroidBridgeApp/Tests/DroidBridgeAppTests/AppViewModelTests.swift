import DroidBridgeTransfer
import Foundation
import Testing
@testable import DroidBridgeApp

private final class StubTransferEngine: TransferEngine, @unchecked Sendable {
    var devices: [DeviceInfo]
    var session: StubDeviceSession

    init(devices: [DeviceInfo], session: StubDeviceSession) {
        self.devices = devices
        self.session = session
    }

    func discoverDevices() async throws -> [DeviceInfo] {
        devices
    }

    func openSession(for deviceID: DeviceID) async throws -> any DeviceSession {
        guard devices.contains(where: { $0.id == deviceID }) else {
            throw TransferError.deviceUnavailable("Device missing")
        }
        return session
    }
}

private final class StubDeviceSession: DeviceSession, @unchecked Sendable {
    let deviceInfo: DeviceInfo
    private let lock = NSLock()
    private var _state: SessionState = .connected
    var storages: [StorageInfo]
    var rootItems: [RemoteItem] = []
    var nestedItems: [RemoteItemID: [RemoteItem]] = [:]
    var uploadedFiles: [RemoteItem] = []
    var createdFolders: [RemoteItem] = []
    var blockUploadUntilCancelled = false
    var delayByParent: [RemoteItemID?: UInt64] = [:]
    var failUploadCollisions = false

    init(deviceInfo: DeviceInfo, storages: [StorageInfo]) {
        self.deviceInfo = deviceInfo
        self.storages = storages
    }

    var state: SessionState {
        lock.withLock { _state }
    }

    func close() async {
        lock.withLock { _state = .closed }
    }

    func listStorages() async throws -> [StorageInfo] {
        storages
    }

    func listItems(in storageID: StorageID, parent: RemoteItemID?) async throws -> [RemoteItem] {
        if let ns = delayByParent[parent], ns > 0 {
            try await Task.sleep(nanoseconds: ns)
        }
        if let parent {
            return (nestedItems[parent] ?? [])
        }
        return rootItems + uploadedFiles + createdFolders
    }

    func metadata(for itemID: RemoteItemID) async throws -> RemoteItem {
        if let found = (rootItems + uploadedFiles + createdFolders).first(where: { $0.id == itemID }) {
            return found
        }
        for list in nestedItems.values {
            if let found = list.first(where: { $0.id == itemID }) {
                return found
            }
        }
        throw TransferError.itemNotFound(itemID)
    }

    func createFolder(named name: String, in storageID: StorageID, parent: RemoteItemID?) async throws -> RemoteItem {
        let folder = RemoteItem(id: RemoteItemID("folder:\(parent?.rawValue ?? "root"):\(name)"), storageID: storageID, parentID: parent, name: name, isDirectory: true, size: 0)
        if let parent {
            var list = nestedItems[parent] ?? []
            list.append(folder)
            nestedItems[parent] = list
        } else {
            createdFolders.append(folder)
        }
        return folder
    }

    func rename(itemID: RemoteItemID, to newName: String) async throws -> RemoteItem {
        throw TransferError.unsupportedOperation("Not needed in stub")
    }

    func delete(itemID: RemoteItemID) async throws {}

    func downloadFile(
        itemID: RemoteItemID,
        to localURL: URL,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> URL {
        let item = try await metadata(for: itemID)
        let resolved = try CollisionResolver.resolveLocalDestination(desiredURL: localURL, policy: collisionPolicy)
        if !resolved.shouldTransfer { return resolved.url }
        try Data("stub-download".utf8).write(to: resolved.url)
        progress?(TransferProgress(operationID: UUID(), bytesTransferred: item.size, totalBytes: item.size, elapsedSeconds: 0.1, state: .completed, isCancelled: false))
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
        if blockUploadUntilCancelled {
            progress?(TransferProgress(operationID: UUID(), bytesTransferred: 10, totalBytes: UInt64(data.count), elapsedSeconds: 0.05, state: .inProgress, isCancelled: false))
            while cancellation?.isCancelled != true {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            lock.withLock { _state = .recoveryRequired }
            throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
        }
        let targetName = remoteName ?? localURL.lastPathComponent
        let existing = try await listItems(in: storageID, parent: parent)
        if failUploadCollisions, collisionPolicy == .fail, existing.contains(where: { $0.name == targetName }) {
            throw TransferError.destinationAlreadyExists(targetName)
        }
        let item = RemoteItem(
            id: RemoteItemID("up:\(parent?.rawValue ?? "root"):\(targetName)"),
            storageID: storageID,
            parentID: parent,
            name: targetName,
            isDirectory: false,
            size: UInt64(data.count)
        )
        if let parent {
            var list = nestedItems[parent] ?? []
            list.append(item)
            nestedItems[parent] = list
        } else {
            uploadedFiles.append(item)
        }
        progress?(TransferProgress(operationID: UUID(), bytesTransferred: item.size, totalBytes: item.size, elapsedSeconds: 0.1, state: .completed, isCancelled: false))
        return item
    }
}

@Suite("DroidBridgeApp ViewModel & Browser Tests")
struct AppViewModelTests {
    @Test("LocalBrowserService lists directories before files and avoids hidden items")
    func localBrowserListing() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeApp_Local_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent("SubFolder"), withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: tempRoot.appendingPathComponent("alpha.txt"))
        try Data("hidden".utf8).write(to: tempRoot.appendingPathComponent(".secret"))
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let items = try await LocalBrowserService.listDirectory(at: tempRoot)
        #expect(items.count == 2)
        #expect(items[0].name == "SubFolder")
        #expect(items[0].isDirectory == true)
        #expect(items[1].name == "alpha.txt")
        #expect(items[1].isDirectory == false)
        #expect(items[1].size == 5)
    }

    @Test("AppViewModel connects, navigates folders, uploads, and downloads cleanly")
    @MainActor
    func viewModelConnectAndTransfer() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeApp_VM_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        let tempRoot = rawRoot.standardizedFileURL.resolvingSymlinksInPath()
        let localFile = tempRoot.appendingPathComponent("upload_me.txt")
        try Data("payload".utf8).write(to: localFile)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let device = DeviceInfo(
            id: DeviceID("usb:1"),
            manufacturer: "INFINIX",
            model: "Infinix X6871",
            friendlyName: "Infinix GT 20 Pro",
            transport: .usbMTP
        )
        let storage = StorageInfo(id: StorageID("s1"), name: "Internal shared storage", totalBytes: 1000, freeBytes: 800)
        let session = StubDeviceSession(deviceInfo: device, storages: [storage])
        let docsFolder = RemoteItem(id: RemoteItemID("r1"), storageID: storage.id, parentID: nil, name: "Documents", isDirectory: true, size: 0)
        let remoteFile = RemoteItem(id: RemoteItemID("r2"), storageID: storage.id, parentID: docsFolder.id, name: "from_phone.txt", isDirectory: false, size: 13)
        session.rootItems = [docsFolder]
        session.nestedItems[docsFolder.id] = [remoteFile]

        let engine = StubTransferEngine(devices: [device], session: session)
        let vm = AppViewModel(engine: engine, initialLocalDirectory: tempRoot, startUSBMonitor: false)
        await vm.startup()

        #expect(vm.connectionStatus.isReady)
        #expect(vm.remoteItems.count == 1)
        #expect(vm.localItems.count == 1)

        // Upload selected Mac file
        vm.selectedLocalItemID = localFile
        #expect(vm.canUpload)
        await vm.uploadSelectedLocalFile()
        #expect(vm.transferPhase == .ready)
        #expect(vm.remoteItems.contains(where: { $0.name == "upload_me.txt" }))

        // Enter nested Android folder & download file
        await vm.openRemoteItem(docsFolder)
        #expect(vm.remoteBreadcrumb.count == 1)
        #expect(vm.remoteItems.first?.name == "from_phone.txt")
        vm.selectedRemoteItemID = remoteFile.id
        #expect(vm.canDownload)
        await vm.downloadSelectedRemoteFile()
        #expect(FileManager.default.fileExists(atPath: tempRoot.appendingPathComponent("from_phone.txt").path))
    }

    @Test("Cancellation immediately sets cancelling state and handles recoveryRequired")
    @MainActor
    func cancellationAndRecoveryState() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeApp_Cancel_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        let tempRoot = rawRoot.standardizedFileURL.resolvingSymlinksInPath()
        let localFile = tempRoot.appendingPathComponent("slow.bin")
        try Data(repeating: 0xAA, count: 1024).write(to: localFile)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let device = DeviceInfo(
            id: DeviceID("usb:1"),
            manufacturer: "INFINIX",
            model: "Infinix X6871",
            friendlyName: "Infinix GT 20 Pro",
            transport: .usbMTP
        )
        let storage = StorageInfo(id: StorageID("s1"), name: "Internal", totalBytes: 1000, freeBytes: 800)
        let session = StubDeviceSession(deviceInfo: device, storages: [storage])
        session.blockUploadUntilCancelled = true
        let engine = StubTransferEngine(devices: [device], session: session)

        let vm = AppViewModel(engine: engine, initialLocalDirectory: tempRoot, startUSBMonitor: false)
        await vm.startup()
        vm.selectedLocalItemID = localFile

        let uploadTask = Task { await vm.uploadSelectedLocalFile() }
        for _ in 0..<50 where !(vm.canCancel && vm.transferQueue.activeItem != nil) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(vm.canCancel)
        vm.cancelActiveTransfer()
        #expect(vm.transferPhase == .cancelling)

        await uploadTask.value
        #expect(vm.needsRecovery == true)
        #expect(vm.transferPhase == .recoveryRequired)

        session.blockUploadUntilCancelled = false
        await vm.recoverSession()
        #expect(vm.needsRecovery == false)
        #expect(vm.transferPhase == .ready)
        #expect(vm.connectionStatus.isReady)
    }

    @Test("Appearance preference defaults to dark and persists changes")
    @MainActor
    func appearancePreferencePersistence() throws {
        let suiteName = "com.droidbridge.macos.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
        let engine = StubTransferEngine(devices: [], session: StubDeviceSession(
            deviceInfo: DeviceInfo(id: DeviceID("usb:1"), manufacturer: "M", model: "X", friendlyName: "Phone", transport: .usbMTP),
            storages: []
        ))

        let vm = AppViewModel(engine: engine, initialLocalDirectory: tempRoot, startUSBMonitor: false, userDefaults: defaults)
        #expect(vm.appearancePreference == .dark)
        #expect(vm.appearancePreference.preferredColorScheme == .dark)

        vm.setAppearancePreference(.light)
        #expect(vm.appearancePreference == .light)
        #expect(vm.appearancePreference.preferredColorScheme == .light)

        let reloaded = AppViewModel(engine: engine, initialLocalDirectory: tempRoot, startUSBMonitor: false, userDefaults: defaults)
        #expect(reloaded.appearancePreference == .light)

        reloaded.setAppearancePreference(.system)
        #expect(reloaded.appearancePreference.preferredColorScheme == nil)
    }

    @Test("Centralized theme tokens match approved Concept 02 Liquid Glass dark and light HEX specification")
    func centralizedThemeTokens() {
        #expect(DroidBridgeHexTokens.darkHexMap["Background"] == 0x101115)
        #expect(DroidBridgeHexTokens.darkHexMap["Surface"] == 0x1C1E23)
        #expect(DroidBridgeHexTokens.darkHexMap["Navigation Surface"] == 0x1C1E23)
        #expect(DroidBridgeHexTokens.darkHexMap["Elevated Surface"] == 0x292D33)
        #expect(DroidBridgeHexTokens.darkHexMap["Glass Surface"] == 0x353B43)
        #expect(DroidBridgeHexTokens.darkHexMap["Primary Accent"] == 0xD0DDBA)
        #expect(DroidBridgeHexTokens.darkHexMap["Strong Accent"] == 0xB8CD97)
        #expect(DroidBridgeHexTokens.darkHexMap["On Primary"] == 0x101115)
        #expect(DroidBridgeHexTokens.darkHexMap["Primary Text"] == 0xF5F5F7)
        #expect(DroidBridgeHexTokens.darkHexMap["Secondary Text"] == 0xB9BDC7)
        #expect(DroidBridgeHexTokens.darkHexMap["Tertiary Text"] == 0x858C98)
        #expect(DroidBridgeHexTokens.darkHexMap["Border / Divider"] == 0x393E46)
        #expect(DroidBridgeHexTokens.darkHexMap["Selected Surface"] == 0x283024)
        #expect(DroidBridgeHexTokens.darkHexMap["Disabled Surface"] == 0x202329)
        #expect(DroidBridgeHexTokens.darkHexMap["Disabled Text"] == 0x6C727D)
        #expect(DroidBridgeHexTokens.darkHexMap["Progress Track"] == 0x2D323A)
        #expect(DroidBridgeHexTokens.darkHexMap["Folder Accent"] == 0xD8B66E)
        #expect(DroidBridgeHexTokens.darkHexMap["Success"] == 0x91C988)
        #expect(DroidBridgeHexTokens.darkHexMap["Warning"] == 0xD8B66E)
        #expect(DroidBridgeHexTokens.darkHexMap["Error"] == 0xEF8989)

        #expect(DroidBridgeHexTokens.lightHexMap["Background"] == 0xF4F3EB)
        #expect(DroidBridgeHexTokens.lightHexMap["Surface"] == 0xE9EBE1)
        #expect(DroidBridgeHexTokens.lightHexMap["Navigation Surface"] == 0xE2E5DA)
        #expect(DroidBridgeHexTokens.lightHexMap["Primary Accent"] == 0x505E38)
        #expect(DroidBridgeHexTokens.lightHexMap["On Primary"] == 0xF7F7EF)
        #expect(DroidBridgeHexTokens.lightHexMap["Primary Text"] == 0x24271F)
        #expect(DroidBridgeHexTokens.lightHexMap["Secondary Text"] == 0x606557)
        #expect(DroidBridgeHexTokens.lightHexMap["Border"] == 0xCDD1C3)
    }

    @Test("UserFacingErrorMapper strips raw MTP/libusb diagnostics from UI messages")
    func errorMappingHidesInternals() {
        let ioErr = TransferError.ioFailure(code: 4, message: "PTP Layer error 02ff: LIBMTP_Get_Storage failed")
        let mapped = UserFacingErrorMapper.message(for: ioErr)
        #expect(!mapped.contains("PTP"))
        #expect(!mapped.contains("LIBMTP"))
        #expect(!mapped.contains("02ff"))

        let disconnectErr = TransferError.deviceDisconnected("usb:0e8d:2008:1:1")
        let mappedDisconnect = UserFacingErrorMapper.message(for: disconnectErr)
        #expect(mappedDisconnect == "Couldn't connect to your phone. Reconnect the USB cable and try again.")
    }

    @Test("Independent Mac & Android navigation histories track Back, Forward, Up, Home, Refresh and breadcrumbs")
    @MainActor
    func navigationHistoriesAndBreadcrumbs() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeApp_Nav_\(UUID().uuidString)", isDirectory: true)
        let dirA = rawRoot.appendingPathComponent("Alpha", isDirectory: true)
        let dirA1 = dirA.appendingPathComponent("Nested", isDirectory: true)
        let dirB = rawRoot.appendingPathComponent("Beta", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try Data("a1".utf8).write(to: dirA1.appendingPathComponent("inside.txt"))
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let tempRoot = rawRoot.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalA = dirA.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalA1 = dirA1.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalB = dirB.standardizedFileURL.resolvingSymlinksInPath()

        let device = DeviceInfo(id: DeviceID("usb:1"), manufacturer: "M", model: "X", friendlyName: "Phone", transport: .usbMTP)
        let storage = StorageInfo(id: StorageID("s1"), name: "Internal shared storage", totalBytes: 1000, freeBytes: 800)
        let session = StubDeviceSession(deviceInfo: device, storages: [storage])
        let folder1 = RemoteItem(id: RemoteItemID("r1"), storageID: storage.id, parentID: nil, name: "Download", isDirectory: true, size: 0)
        let folder2 = RemoteItem(id: RemoteItemID("r2"), storageID: storage.id, parentID: folder1.id, name: "Photos", isDirectory: true, size: 0)
        let folder3 = RemoteItem(id: RemoteItemID("r3"), storageID: storage.id, parentID: nil, name: "Music", isDirectory: true, size: 0)
        session.rootItems = [folder1, folder3]
        session.nestedItems[folder1.id] = [folder2]
        session.nestedItems[folder2.id] = []

        let vm = AppViewModel(engine: StubTransferEngine(devices: [device], session: session), initialLocalDirectory: tempRoot, startUSBMonitor: false)
        await vm.startup()

        // Local navigation Back/Forward and obsolete Forward clearing
        #expect(!vm.canGoLocalBack)
        #expect(!vm.canGoLocalForward)
        await vm.navigateLocal(to: canonicalA)
        await vm.navigateLocal(to: canonicalA1)
        #expect(vm.canGoLocalBack)
        await vm.navigateLocalBack()
        #expect(vm.localDirectory == canonicalA)
        #expect(vm.canGoLocalForward)
        await vm.navigateLocal(to: canonicalB)
        #expect(!vm.canGoLocalForward)
        #expect(vm.localDirectory == canonicalB)
        await vm.navigateLocalUp()
        #expect(vm.localDirectory == tempRoot)

        // Remote navigation Back/Forward, breadcrumbs, and Refresh stability
        #expect(vm.remoteBreadcrumbs.map(\.title) == ["Internal shared storage"])
        await vm.openRemoteItem(folder1)
        await vm.openRemoteItem(folder2)
        #expect(vm.remoteBreadcrumbs.map(\.title) == ["Internal shared storage", "Download", "Photos"])
        await vm.navigateRemoteBack()
        #expect(vm.remoteBreadcrumbs.map(\.title) == ["Internal shared storage", "Download"])
        await vm.refreshRemote()
        #expect(vm.canGoRemoteBack)
        #expect(vm.canGoRemoteForward)
        await vm.navigateRemoteForward()
        #expect(vm.remoteBreadcrumbs.map(\.title) == ["Internal shared storage", "Download", "Photos"])
        // Breadcrumb index 0 jumps back to Download without losing root
        await vm.navigateRemote(toBreadcrumbIndex: 0)
        #expect(vm.remoteBreadcrumbs.map(\.title) == ["Internal shared storage", "Download"])
        // Navigating to Download again clears Forward, going Home goes to root
        await vm.navigateRemoteToRoot()
        #expect(vm.remoteBreadcrumb.isEmpty)
        #expect(vm.remoteBreadcrumbs.map(\.title) == ["Internal shared storage"])

        // Session recovery resets stale remote history cleanly
        await vm.openRemoteItem(folder3)
        #expect(vm.canGoRemoteBack)
        await vm.recoverSession()
        #expect(!vm.canGoRemoteBack)
        #expect(vm.remoteBreadcrumb.isEmpty)
    }

    @Test("Stale async remote directory responses do not overwrite newer navigation")
    @MainActor
    func staleAsyncNavigationDiscarded() async throws {
        let device = DeviceInfo(id: DeviceID("usb:1"), manufacturer: "M", model: "X", friendlyName: "Phone", transport: .usbMTP)
        let storage = StorageInfo(id: StorageID("s1"), name: "Internal", totalBytes: 1000, freeBytes: 800)
        let session = StubDeviceSession(deviceInfo: device, storages: [storage])
        let slowFolder = RemoteItem(id: RemoteItemID("slow"), storageID: storage.id, parentID: nil, name: "Slow", isDirectory: true, size: 0)
        let fastFolder = RemoteItem(id: RemoteItemID("fast"), storageID: storage.id, parentID: nil, name: "Fast", isDirectory: true, size: 0)
        let staleItem = RemoteItem(id: RemoteItemID("sfile"), storageID: storage.id, parentID: slowFolder.id, name: "stale.txt", isDirectory: false, size: 10)
        let freshItem = RemoteItem(id: RemoteItemID("ffile"), storageID: storage.id, parentID: fastFolder.id, name: "fresh.txt", isDirectory: false, size: 20)
        session.rootItems = [slowFolder, fastFolder]
        session.nestedItems[slowFolder.id] = [staleItem]
        session.nestedItems[fastFolder.id] = [freshItem]

        let vm = AppViewModel(engine: StubTransferEngine(devices: [device], session: session), initialLocalDirectory: FileManager.default.temporaryDirectory, startUSBMonitor: false)
        await vm.startup()

        session.delayByParent[slowFolder.id] = 150_000_000
        session.delayByParent[fastFolder.id] = 10_000_000

        let firstTask = Task { await vm.openRemoteItem(slowFolder) }
        try await Task.sleep(nanoseconds: 25_000_000)
        await vm.navigateRemoteToRoot()
        await vm.openRemoteItem(fastFolder)
        await firstTask.value

        #expect(vm.remoteItems.map(\.name) == ["fresh.txt"])
        #expect(vm.remoteBreadcrumb.last?.name == "Fast")
    }

    @Test("Multi-selection handles single, Command, Shift, Select All and focused pane shortcuts")
    @MainActor
    func multiSelectionAndFocus() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeApp_Sel_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        let f1 = rawRoot.appendingPathComponent("a.txt")
        let f2 = rawRoot.appendingPathComponent("b.txt")
        let f3 = rawRoot.appendingPathComponent("c.txt")
        try Data("1".utf8).write(to: f1)
        try Data("2".utf8).write(to: f2)
        try Data("3".utf8).write(to: f3)
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let tempRoot = rawRoot.standardizedFileURL.resolvingSymlinksInPath()
        let device = DeviceInfo(id: DeviceID("usb:1"), manufacturer: "M", model: "X", friendlyName: "Phone", transport: .usbMTP)
        let storage = StorageInfo(id: StorageID("s1"), name: "Internal", totalBytes: 1000, freeBytes: 800)
        let session = StubDeviceSession(deviceInfo: device, storages: [storage])
        session.rootItems = [
            RemoteItem(id: RemoteItemID("r1"), storageID: storage.id, parentID: nil, name: "p1.txt", isDirectory: false, size: 1),
            RemoteItem(id: RemoteItemID("r2"), storageID: storage.id, parentID: nil, name: "p2.txt", isDirectory: false, size: 2)
        ]

        let vm = AppViewModel(engine: StubTransferEngine(devices: [device], session: session), initialLocalDirectory: tempRoot, startUSBMonitor: false)
        await vm.startup()

        #expect(vm.localItems.count == 3)
        // Single click item 0
        vm.handleLocalRowClick(vm.localItems[0], commandPressed: false, shiftPressed: false)
        #expect(vm.focusedPane == .mac)
        #expect(vm.selectedLocalItems.count == 1)

        // Shift-click item 2 -> selects range 0..2
        vm.handleLocalRowClick(vm.localItems[2], commandPressed: false, shiftPressed: true)
        #expect(vm.selectedLocalItems.count == 3)

        // Command-click item 1 -> toggles item 1 off
        vm.handleLocalRowClick(vm.localItems[1], commandPressed: true, shiftPressed: false)
        #expect(vm.selectedLocalItems.map(\.name) == ["a.txt", "c.txt"])
        #expect(vm.remoteSelection.isEmpty)

        // Switch focus to Phone and Select All
        vm.handleRemoteRowClick(vm.remoteItems[0], commandPressed: false, shiftPressed: false)
        #expect(vm.focusedPane == .android)
        vm.selectAllInFocusedPane()
        #expect(vm.remoteSelection.count == 2)
        #expect(vm.selectedLocalItems.count == 2)
    }

    @Test("Mac quick locations enumerate favorites and mounted volumes safely without system pseudo-volumes")
    func macQuickLocationsAndBreadcrumbs() {
        let favorites = LocalBrowserService.favoriteLocations()
        #expect(favorites.contains(where: { $0.title == "Home" }))

        let volumes = LocalBrowserService.mountedVolumeLocations()
        #expect(!volumes.isEmpty)
        #expect(!volumes.contains(where: { $0.url.path.hasPrefix("/System/") }))

        let home = LocalBrowserService.defaultDirectory()
        let nested = home.appendingPathComponent("Documents/DroidBridge", isDirectory: true)
        let crumbs = LocalBrowserService.breadcrumbSegments(for: nested, homeDirectory: home)
        #expect(crumbs.map(\.title) == ["Home", "Documents", "DroidBridge"])
    }

    @Test("Drag-and-drop validates payloads, rejects stale sessions, transfers batches/folders, prevents overwrites and preserves sources")
    @MainActor
    func dragDropValidationAndTransfers() async throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeApp_DnD_\(UUID().uuidString)", isDirectory: true)
        let folderSrc = rawRoot.appendingPathComponent("PackFolder", isDirectory: true)
        let destLocal = rawRoot.appendingPathComponent("MacDest", isDirectory: true)
        try FileManager.default.createDirectory(at: folderSrc, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destLocal, withIntermediateDirectories: true)
        let file1 = rawRoot.appendingPathComponent("one.txt")
        let nestedFile = folderSrc.appendingPathComponent("nested.txt")
        try Data("one".utf8).write(to: file1)
        try Data("nested".utf8).write(to: nestedFile)
        defer { try? FileManager.default.removeItem(at: rawRoot) }

        let tempRoot = rawRoot.standardizedFileURL.resolvingSymlinksInPath()
        let device = DeviceInfo(id: DeviceID("usb:1"), manufacturer: "M", model: "X", friendlyName: "Phone", transport: .usbMTP)
        let storage = StorageInfo(id: StorageID("s1"), name: "Internal", totalBytes: 1000, freeBytes: 800)
        let session = StubDeviceSession(deviceInfo: device, storages: [storage])
        session.failUploadCollisions = true
        let targetPhoneFolder = RemoteItem(id: RemoteItemID("rTarget"), storageID: storage.id, parentID: nil, name: "DropHere", isDirectory: true, size: 0)
        let phoneDownloadFile = RemoteItem(id: RemoteItemID("rDown"), storageID: storage.id, parentID: nil, name: "existing.txt", isDirectory: false, size: 5)
        session.rootItems = [targetPhoneFolder, phoneDownloadFile]
        session.nestedItems[targetPhoneFolder.id] = []

        let vm = AppViewModel(engine: StubTransferEngine(devices: [device], session: session), initialLocalDirectory: tempRoot, startUSBMonitor: false)
        await vm.startup()

        // Drop batch containing one file + one folder onto a target Android folder
        let uploaded = await vm.handleLocalDropToRemote(
            rawURLs: [file1, folderSrc, rawRoot.appendingPathComponent("missing.txt")],
            targetFolder: targetPhoneFolder,
            deduplicate: false
        )
        #expect(uploaded == true)
        #expect(vm.transferPhase == .ready)
        // Original Mac sources remain intact (Copy, never Move)
        #expect(FileManager.default.fileExists(atPath: file1.path))
        #expect(FileManager.default.fileExists(atPath: nestedFile.path))
        let itemsInTarget = session.nestedItems[targetPhoneFolder.id] ?? []
        #expect(itemsInTarget.contains(where: { $0.name == "one.txt" && !$0.isDirectory }))
        #expect(itemsInTarget.contains(where: { $0.name == "PackFolder" && $0.isDirectory }))

        // Conflict resolution Cancel aborts upload safely without overwriting
        vm.conflictResolutionOverride = { _ in TransferConflictResolution(action: .cancel) }
        let collisionUpload = await vm.handleLocalDropToRemote(
            rawURLs: [file1],
            targetFolder: targetPhoneFolder,
            deduplicate: false
        )
        #expect(collisionUpload == false)
        #expect(vm.transferPhase == .cancelled)

        // Conflict resolution Keep Both uploads uniquely named file without overwriting existing
        vm.conflictResolutionOverride = { _ in TransferConflictResolution(action: .keepBoth) }
        let keepBothUpload = await vm.handleLocalDropToRemote(
            rawURLs: [file1],
            targetFolder: targetPhoneFolder,
            deduplicate: false
        )
        #expect(keepBothUpload == true)
        #expect((session.nestedItems[targetPhoneFolder.id] ?? []).contains(where: { $0.name == "one (1).txt" }))

        // Stale remote drag payload rejected after session token mismatch
        let stalePayload = RemoteDragBatchPayload(
            sessionToken: UUID(),
            deviceID: device.id,
            storageID: storage.id,
            itemIDs: [phoneDownloadFile.id]
        )
        let staleRejected = await vm.handleRemoteDropToLocal(payload: stalePayload, targetFolderURL: destLocal, deduplicate: false)
        #expect(staleRejected == false)

        // Valid remote drop saves into target Mac folder and respects conflict resolution
        let validPayload = try #require(vm.remoteDragPayload(startingFrom: phoneDownloadFile))
        let saved = await vm.handleRemoteDropToLocal(payload: validPayload, targetFolderURL: destLocal, deduplicate: false)
        #expect(saved == true)
        let downloadedPath = destLocal.appendingPathComponent("existing.txt")
        #expect(FileManager.default.fileExists(atPath: downloadedPath.path))

        // Skip preserves existing file cleanly
        try Data("KEEP_ME".utf8).write(to: downloadedPath)
        vm.conflictResolutionOverride = { _ in TransferConflictResolution(action: .skip) }
        let collisionDownload = await vm.handleRemoteDropToLocal(payload: validPayload, targetFolderURL: destLocal, deduplicate: false)
        #expect(collisionDownload == true)
        #expect(!FileManager.default.fileExists(atPath: destLocal.appendingPathComponent("existing (1).txt").path))
        let preservedContent = try Data(contentsOf: downloadedPath)
        #expect(String(data: preservedContent, encoding: .utf8) == "KEEP_ME")

        // Deduplicator rejects rapid duplicate drop callbacks
        let deduplicator = DropDeduplicator()
        #expect(await deduplicator.shouldAccept(minimumInterval: 0.5) == true)
        #expect(await deduplicator.shouldAccept(minimumInterval: 0.5) == false)
    }
}
