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
    var blockUploadUntilCancelled = false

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
        if let parent {
            return nestedItems[parent] ?? []
        }
        return rootItems + uploadedFiles
    }

    func metadata(for itemID: RemoteItemID) async throws -> RemoteItem {
        if let found = (rootItems + uploadedFiles).first(where: { $0.id == itemID }) {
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
        RemoteItem(id: RemoteItemID("folder:\(name)"), storageID: storageID, parentID: parent, name: name, isDirectory: true, size: 0)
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
        let item = RemoteItem(
            id: RemoteItemID("up:\(remoteName ?? localURL.lastPathComponent)"),
            storageID: storageID,
            parentID: parent,
            name: remoteName ?? localURL.lastPathComponent,
            isDirectory: false,
            size: UInt64(data.count)
        )
        uploadedFiles.append(item)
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
        try await Task.sleep(nanoseconds: 50_000_000)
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

    @Test("Centralized theme tokens match approved dark and light HEX specification")
    func centralizedThemeTokens() {
        #expect(DroidBridgeHexTokens.darkHexMap["Background"] == 0x191B18)
        #expect(DroidBridgeHexTokens.darkHexMap["Surface"] == 0x282B24)
        #expect(DroidBridgeHexTokens.darkHexMap["Navigation Surface"] == 0x131512)
        #expect(DroidBridgeHexTokens.darkHexMap["Elevated Surface"] == 0x30342B)
        #expect(DroidBridgeHexTokens.darkHexMap["Primary Accent"] == 0xC2CB9C)
        #expect(DroidBridgeHexTokens.darkHexMap["On Primary"] == 0x191B18)
        #expect(DroidBridgeHexTokens.darkHexMap["Primary Text"] == 0xEEEBDD)
        #expect(DroidBridgeHexTokens.darkHexMap["Secondary Text"] == 0xB0B2A6)
        #expect(DroidBridgeHexTokens.darkHexMap["Tertiary Text"] == 0x858A7E)
        #expect(DroidBridgeHexTokens.darkHexMap["Border / Divider"] == 0x393D34)
        #expect(DroidBridgeHexTokens.darkHexMap["Selected Surface"] == 0x363D2E)
        #expect(DroidBridgeHexTokens.darkHexMap["Disabled Surface"] == 0x292C26)
        #expect(DroidBridgeHexTokens.darkHexMap["Disabled Text"] == 0x777B71)
        #expect(DroidBridgeHexTokens.darkHexMap["Progress Track"] == 0x34392F)
        #expect(DroidBridgeHexTokens.darkHexMap["Muted Gold"] == 0xC8A675)
        #expect(DroidBridgeHexTokens.darkHexMap["Success"] == 0x8DBB87)
        #expect(DroidBridgeHexTokens.darkHexMap["Warning"] == 0xD4B078)
        #expect(DroidBridgeHexTokens.darkHexMap["Error"] == 0xD98680)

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
}
