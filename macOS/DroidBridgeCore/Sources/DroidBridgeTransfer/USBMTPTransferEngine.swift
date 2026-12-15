import CMTPBridge
import Foundation

public struct RetryPolicy: Equatable, Sendable {
    public let maxAttempts: Int
    public let initialDelaySeconds: TimeInterval
    public let multiplier: Double
    public let maxDelaySeconds: TimeInterval

    public init(
        maxAttempts: Int = 4,
        initialDelaySeconds: TimeInterval = 0.4,
        multiplier: Double = 2.0,
        maxDelaySeconds: TimeInterval = 3.0
    ) {
        self.maxAttempts = max(1, maxAttempts)
        self.initialDelaySeconds = max(0.0, initialDelaySeconds)
        self.multiplier = max(1.0, multiplier)
        self.maxDelaySeconds = max(initialDelaySeconds, maxDelaySeconds)
    }

    public func delay(forAttempt attempt: Int) -> TimeInterval {
        guard attempt > 1 else { return 0 }
        let raw = initialDelaySeconds * pow(multiplier, Double(attempt - 2))
        return min(maxDelaySeconds, raw)
    }
}

private struct ParsedDeviceID: Equatable {
    let vendorID: UInt16
    let productID: UInt16
    let busLocation: UInt32
    let devnum: UInt8

    var rawString: String {
        String(format: "usb:%04x:%04x:%u:%u", vendorID, productID, busLocation, devnum)
    }

    static func parse(_ id: DeviceID) -> ParsedDeviceID? {
        let parts = id.rawValue.split(separator: ":")
        guard parts.count == 5, parts[0] == "usb",
              let vid = UInt16(parts[1], radix: 16),
              let pid = UInt16(parts[2], radix: 16),
              let bus = UInt32(parts[3]),
              let dev = UInt8(parts[4]) else {
            return nil
        }
        return ParsedDeviceID(vendorID: vid, productID: pid, busLocation: bus, devnum: dev)
    }
}

private struct ParsedStorageID: Equatable {
    let storageID: UInt32

    var rawString: String {
        String(format: "mtp-storage:0x%08x", storageID)
    }

    static func parse(_ id: StorageID) -> ParsedStorageID? {
        guard id.rawValue.hasPrefix("mtp-storage:0x") else { return nil }
        let hex = String(id.rawValue.dropFirst("mtp-storage:0x".count))
        guard let value = UInt32(hex, radix: 16) else { return nil }
        return ParsedStorageID(storageID: value)
    }
}

private struct ParsedItemID: Equatable {
    let storageID: UInt32
    let objectID: UInt32

    var rawString: String {
        String(format: "mtp:0x%08x:0x%08x", storageID, objectID)
    }

    static func parse(_ id: RemoteItemID) -> ParsedItemID? {
        let parts = id.rawValue.split(separator: ":")
        guard parts.count == 3, parts[0] == "mtp",
              parts[1].hasPrefix("0x"), parts[2].hasPrefix("0x"),
              let storage = UInt32(parts[1].dropFirst(2), radix: 16),
              let object = UInt32(parts[2].dropFirst(2), radix: 16) else {
            return nil
        }
        return ParsedItemID(storageID: storage, objectID: object)
    }
}

private final class ProgressCallbackBox: @unchecked Sendable {
    let operationID: UUID
    let totalBytes: UInt64
    let startedAt: CFAbsoluteTime
    let token: TransferCancellationToken?
    let handler: (@Sendable (TransferProgress) -> Void)?
    private let lock = NSLock()
    private var _lastReportedBytes: UInt64 = 0
    private var _nativeFinished = false

    init(
        operationID: UUID,
        totalBytes: UInt64,
        startedAt: CFAbsoluteTime,
        token: TransferCancellationToken?,
        handler: (@Sendable (TransferProgress) -> Void)?
    ) {
        self.operationID = operationID
        self.totalBytes = totalBytes
        self.startedAt = startedAt
        self.token = token
        self.handler = handler
    }

    var lastReportedBytes: UInt64 {
        lock.withLock { _lastReportedBytes }
    }

    func report(sent: UInt64, total: UInt64) {
        let isCancelledNow = token?.isCancelled ?? false
        lock.withLock { _lastReportedBytes = sent }
        guard let handler else { return }
        let effectiveTotal = total > 0 ? total : totalBytes
        let elapsed = CFAbsoluteTimeGetCurrent() - startedAt
        handler(
            TransferProgress(
                operationID: operationID,
                bytesTransferred: sent,
                totalBytes: effectiveTotal,
                elapsedSeconds: elapsed,
                state: isCancelledNow ? .cancelling : .inProgress,
                isCancelled: isCancelledNow
            )
        )
    }

    func notifyCancellingImmediately() {
        let (bytes, finished) = lock.withLock { (_lastReportedBytes, _nativeFinished) }
        guard !finished, let handler else { return }
        let elapsed = CFAbsoluteTimeGetCurrent() - startedAt
        handler(
            TransferProgress(
                operationID: operationID,
                bytesTransferred: bytes,
                totalBytes: totalBytes,
                elapsedSeconds: elapsed,
                state: .cancellationRequested,
                isCancelled: true
            )
        )
        handler(
            TransferProgress(
                operationID: operationID,
                bytesTransferred: bytes,
                totalBytes: totalBytes,
                elapsedSeconds: elapsed,
                state: .cancelling,
                isCancelled: true
            )
        )
    }

    func markNativeFinished() {
        lock.withLock { _nativeFinished = true }
    }
}

private final class CancelFlagBox: @unchecked Sendable {
    let pointer: OpaquePointer?

    init() {
        self.pointer = db_mtp_cancel_flag_create()
    }

    deinit {
        if let pointer {
            db_mtp_cancel_flag_destroy(pointer)
        }
    }

    func cancel() {
        if let pointer {
            db_mtp_cancel_flag_cancel(pointer)
        }
    }
}

private func cProgressTrampoline(sent: UInt64, total: UInt64, context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let box = Unmanaged<ProgressCallbackBox>.fromOpaque(context).takeUnretainedValue()
    box.report(sent: sent, total: total)
}

public final class USBMTPTransferEngine: TransferEngine, @unchecked Sendable {
    private let retryPolicy: RetryPolicy
    private let registryLock = NSLock()
    private var activeSessionsByDeviceID: [DeviceID: USBMTPDeviceSession] = [:]
    private let discoveryQueue = DispatchQueue(label: "com.droidbridge.usb.mtp.discovery", qos: .userInitiated)

    public init(retryPolicy: RetryPolicy = RetryPolicy()) {
        self.retryPolicy = retryPolicy
        db_mtp_init()
    }

    public func discoverDevices() async throws -> [DeviceInfo] {
        try await withCheckedThrowingContinuation { continuation in
            discoveryQueue.async { [self] in
                registryLock.lock()
                let activeInfos = activeSessionsByDeviceID.values
                    .filter { $0.state != .closed && $0.state != .disconnected && $0.state != .failed }
                    .map(\.deviceInfo)
                let hasActiveSessions = !activeInfos.isEmpty
                registryLock.unlock()

                if hasActiveSessions {
                    // Never invoke LIBMTP_Detect_Raw_Devices while an active MTP session owns the USB bus.
                    continuation.resume(returning: activeInfos)
                    return
                }

                var rawPtr: UnsafeMutablePointer<db_mtp_raw_device_info_t>?
                var rawCount: Int32 = 0
                var errMsgPtr: UnsafeMutablePointer<CChar>?

                let status = db_mtp_detect_devices(&rawPtr, &rawCount, &errMsgPtr)
                let errMsg = takeCString(errMsgPtr)
                defer {
                    if let rawPtr {
                        db_mtp_free_detected_devices(rawPtr, rawCount)
                    }
                }

                guard status == DB_MTP_OK else {
                    continuation.resume(throwing: mapBridgeError(status: status, message: errMsg ?? "Device detection failed"))
                    return
                }

                var devices: [DeviceInfo] = []
                if let rawPtr, rawCount > 0 {
                    for i in 0..<Int(rawCount) {
                        let entry = rawPtr[i]
                        let parsed = ParsedDeviceID(
                            vendorID: entry.vendor_id,
                            productID: entry.product_id,
                            busLocation: entry.bus_location,
                            devnum: entry.devnum
                        )
                        let vendor = entry.vendor.map { String(cString: $0) } ?? "Unknown"
                        let product = entry.product.map { String(cString: $0) } ?? "MTP Device"
                        devices.append(
                            DeviceInfo(
                                id: DeviceID(parsed.rawString),
                                manufacturer: vendor,
                                model: product,
                                friendlyName: product,
                                deviceVersion: nil,
                                transport: .usbMTP,
                                capabilities: TransferCapabilities()
                            )
                        )
                    }
                }
                continuation.resume(returning: devices)
            }
        }
    }

    public func openSession(for deviceID: DeviceID) async throws -> any DeviceSession {
        guard let parsed = ParsedDeviceID.parse(deviceID) else {
            throw TransferError.deviceUnavailable("Invalid USB device identifier: \(deviceID.rawValue)")
        }

        return try await withCheckedThrowingContinuation { continuation in
            discoveryQueue.async { [self] in
                registryLock.lock()
                if let existing = activeSessionsByDeviceID[deviceID],
                   existing.state != .closed && existing.state != .disconnected && existing.state != .failed {
                    registryLock.unlock()
                    continuation.resume(throwing: TransferError.deviceBusy("An active MTP session already owns \(deviceID.rawValue)"))
                    return
                }
                if !activeSessionsByDeviceID.values.filter({
                    $0.state != .closed && $0.state != .disconnected && $0.state != .failed
                }).isEmpty {
                    registryLock.unlock()
                    continuation.resume(throwing: TransferError.deviceBusy("Another active MTP session is currently open"))
                    return
                }
                registryLock.unlock()

                var lastMessage = "Unknown session open error"
                var lastStatus = DB_MTP_ERR_CONNECTING

                for attempt in 1...retryPolicy.maxAttempts {
                    let delay = retryPolicy.delay(forAttempt: attempt)
                    if delay > 0 {
                        Thread.sleep(forTimeInterval: delay)
                    }

                    var sessionPtr: OpaquePointer?
                    var details = db_mtp_device_details_t()
                    var errMsgPtr: UnsafeMutablePointer<CChar>?

                    let status = db_mtp_open_session(
                        parsed.busLocation,
                        parsed.devnum,
                        parsed.vendorID,
                        parsed.productID,
                        attempt > 1,
                        &sessionPtr,
                        &details,
                        &errMsgPtr
                    )
                    let errMsg = takeCString(errMsgPtr)

                    if status == DB_MTP_OK, let sessionPtr {
                        let manufacturer = details.manufacturer.map { String(cString: $0) } ?? "Unknown"
                        let model = details.model.map { String(cString: $0) } ?? "Android MTP"
                        let friendly = details.friendly_name.map { String(cString: $0) } ?? model
                        let version = details.device_version.map { String(cString: $0) }
                        let capabilities = TransferCapabilities(
                            supportsPartialObjectRead: details.supports_partial_read,
                            supportsPartialObjectWrite: details.supports_partial_write,
                            supportsMoveObject: details.supports_move_object,
                            supportsCopyObject: details.supports_copy_object,
                            canFetchThumbnails: true
                        )
                        db_mtp_free_device_details(&details)

                        let info = DeviceInfo(
                            id: deviceID,
                            manufacturer: manufacturer,
                            model: model,
                            friendlyName: friendly,
                            deviceVersion: version,
                            transport: .usbMTP,
                            capabilities: capabilities
                        )

                        let session = USBMTPDeviceSession(
                            deviceInfo: info,
                            nativeHandle: sessionPtr,
                            onRelease: { [weak self] closedID in
                                self?.unregisterSession(for: closedID)
                            }
                        )

                        registryLock.lock()
                        activeSessionsByDeviceID[deviceID] = session
                        registryLock.unlock()

                        continuation.resume(returning: session)
                        return
                    }

                    db_mtp_free_device_details(&details)
                    lastStatus = status
                    lastMessage = errMsg ?? "db_mtp_open_session failed (code \(status.rawValue))"

                    if status == DB_MTP_ERR_NO_DEVICE && attempt == 1 {
                        // Allow one retry in case device just re-enumerated, otherwise exit early on later attempts.
                        continue
                    } else if status == DB_MTP_ERR_NO_DEVICE && attempt >= 2 {
                        continuation.resume(throwing: TransferError.deviceUnavailable(lastMessage))
                        return
                    }
                }

                if lastStatus == DB_MTP_ERR_NO_DEVICE {
                    continuation.resume(throwing: TransferError.deviceUnavailable(lastMessage))
                } else {
                    continuation.resume(
                        throwing: TransferError.sessionOpenFailed(
                            attempts: retryPolicy.maxAttempts,
                            underlying: lastMessage
                        )
                    )
                }
            }
        }
    }

    private func unregisterSession(for deviceID: DeviceID) {
        registryLock.lock()
        activeSessionsByDeviceID.removeValue(forKey: deviceID)
        registryLock.unlock()
    }

    /// Asynchronously closes a session (including one in `recoveryRequired` state)
    /// and opens a fresh ready session for the same device.
    public func recoverSession(
        closing previous: any DeviceSession,
        settlementDelaySeconds: TimeInterval = 1.0
    ) async throws -> any DeviceSession {
        let targetID = previous.deviceInfo.id
        await previous.close()
        if settlementDelaySeconds > 0 {
            try await Task.sleep(nanoseconds: UInt64(settlementDelaySeconds * 1_000_000_000))
        }
        return try await openSession(for: targetID)
    }
}

private enum SessionOperationPriority {
    case high
    case low
}

public final class USBMTPDeviceSession: DeviceSession, @unchecked Sendable {
    public let deviceInfo: DeviceInfo

    private let stateLock = NSLock()
    private var _state: SessionState = .connected
    private var nativeHandle: OpaquePointer?
    private let ioQueue: DispatchQueue
    private let priorityLock = NSLock()
    private var highPriorityQueue: [@Sendable () -> Void] = []
    private var lowPriorityQueue: [@Sendable () -> Void] = []
    private var isDrainingQueue = false
    private let onRelease: @Sendable (DeviceID) -> Void

    init(
        deviceInfo: DeviceInfo,
        nativeHandle: OpaquePointer,
        onRelease: @escaping @Sendable (DeviceID) -> Void
    ) {
        self.deviceInfo = deviceInfo
        self.nativeHandle = nativeHandle
        self.onRelease = onRelease
        self.ioQueue = DispatchQueue(label: "com.droidbridge.usb.mtp.session.\(deviceInfo.id.rawValue)", qos: .userInitiated)
    }

    deinit {
        if let handle = nativeHandle {
            db_mtp_close_session(handle)
            nativeHandle = nil
        }
    }

    public var state: SessionState {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _state
    }

    public func close() async {
        await withCheckedContinuation { continuation in
            ioQueue.async { [self] in
                stateLock.lock()
                let handle = nativeHandle
                nativeHandle = nil
                if _state != .disconnected && _state != .recoveryRequired {
                    _state = .closed
                }
                stateLock.unlock()

                if let handle {
                    db_mtp_close_session(handle)
                }
                onRelease(deviceInfo.id)
                continuation.resume()
            }
        }
    }

    public func listStorages() async throws -> [StorageInfo] {
        try await executeSerialized { [self] handle in
            var storagePtr: UnsafeMutablePointer<db_mtp_storage_info_t>?
            var count: Int32 = 0
            var errMsgPtr: UnsafeMutablePointer<CChar>?

            let status = db_mtp_list_storages(handle, &storagePtr, &count, &errMsgPtr)
            let errMsg = takeCString(errMsgPtr)
            defer {
                if let storagePtr {
                    db_mtp_free_storages(storagePtr, count)
                }
            }

            if status != DB_MTP_OK {
                throw self.handleErrorStatus(status, message: errMsg ?? "Failed to list storages")
            }

            var result: [StorageInfo] = []
            if let storagePtr, count > 0 {
                for i in 0..<Int(count) {
                    let s = storagePtr[i]
                    let parsedID = ParsedStorageID(storageID: s.storage_id)
                    let desc = s.description.map { String(cString: $0) } ?? "Android Storage"
                    let vol = s.volume_identifier.map { String(cString: $0) }
                    result.append(
                        StorageInfo(
                            id: StorageID(parsedID.rawString),
                            name: desc,
                            volumeIdentifier: vol,
                            totalBytes: s.max_capacity,
                            freeBytes: s.free_space_bytes,
                            isReadOnly: s.access_capability == 1
                        )
                    )
                }
            }
            return result
        }
    }

    public func listItems(in storageID: StorageID, parent: RemoteItemID?) async throws -> [RemoteItem] {
        guard let parsedStorage = ParsedStorageID.parse(storageID) else {
            throw TransferError.storageNotFound(storageID)
        }
        let parsedParent: ParsedItemID?
        if let parent {
            guard let p = ParsedItemID.parse(parent) else {
                throw TransferError.itemNotFound(parent)
            }
            parsedParent = p
        } else {
            parsedParent = nil
        }

        return try await executeSerialized { [self] handle in
            try self.listItemsSync(
                handle: handle,
                storageID: parsedStorage.storageID,
                parentObjectID: parsedParent?.objectID ?? 0,
                isRoot: parsedParent == nil,
                swiftStorageID: storageID
            )
        }
    }

    public func metadata(for itemID: RemoteItemID) async throws -> RemoteItem {
        guard let parsed = ParsedItemID.parse(itemID) else {
            throw TransferError.itemNotFound(itemID)
        }

        return try await executeSerialized { [self] handle in
            try self.metadataSync(handle: handle, parsed: parsed)
        }
    }

    public func createFolder(named name: String, in storageID: StorageID, parent: RemoteItemID?) async throws -> RemoteItem {
        try CollisionResolver.validateItemName(name)
        guard let parsedStorage = ParsedStorageID.parse(storageID) else {
            throw TransferError.storageNotFound(storageID)
        }
        let parsedParent: ParsedItemID?
        if let parent {
            guard let p = ParsedItemID.parse(parent) else {
                throw TransferError.itemNotFound(parent)
            }
            parsedParent = p
        } else {
            parsedParent = nil
        }

        return try await executeSerialized { [self] handle in
            let existing = try self.listItemsSync(
                handle: handle,
                storageID: parsedStorage.storageID,
                parentObjectID: parsedParent?.objectID ?? 0,
                isRoot: parsedParent == nil,
                swiftStorageID: storageID
            )
            if existing.contains(where: { CollisionResolver.namesEqual($0.name, name) }) {
                throw TransferError.destinationAlreadyExists(name)
            }

            var folderID: UInt32 = 0
            var errMsgPtr: UnsafeMutablePointer<CChar>?
            let status = name.withCString { cName in
                db_mtp_create_folder(
                    handle,
                    cName,
                    parsedStorage.storageID,
                    parsedParent?.objectID ?? 0,
                    parsedParent == nil,
                    &folderID,
                    &errMsgPtr
                )
            }
            let errMsg = takeCString(errMsgPtr)
            guard status == DB_MTP_OK, folderID != 0 else {
                throw self.handleErrorStatus(status, message: errMsg ?? "Failed to create folder \(name)")
            }

            let createdParsed = ParsedItemID(storageID: parsedStorage.storageID, objectID: folderID)
            if let fetched = try? self.metadataSync(handle: handle, parsed: createdParsed) {
                return fetched
            }
            return RemoteItem(
                id: RemoteItemID(createdParsed.rawString),
                storageID: storageID,
                parentID: parent,
                name: name,
                isDirectory: true,
                size: 0,
                modifiedAt: nil
            )
        }
    }

    public func rename(itemID: RemoteItemID, to newName: String) async throws -> RemoteItem {
        try CollisionResolver.validateItemName(newName)
        guard let parsed = ParsedItemID.parse(itemID) else {
            throw TransferError.itemNotFound(itemID)
        }

        return try await executeSerialized { [self] handle in
            let current = try self.metadataSync(handle: handle, parsed: parsed)
            let parentParsed = current.parentID.flatMap(ParsedItemID.parse)
            let siblings = try self.listItemsSync(
                handle: handle,
                storageID: parsed.storageID,
                parentObjectID: parentParsed?.objectID ?? 0,
                isRoot: parentParsed == nil,
                swiftStorageID: current.storageID
            )
            if siblings.contains(where: { CollisionResolver.namesEqual($0.name, newName) && $0.id != itemID }) {
                throw TransferError.destinationAlreadyExists(newName)
            }

            var errMsgPtr: UnsafeMutablePointer<CChar>?
            let status = newName.withCString { cName in
                db_mtp_rename_object(handle, parsed.objectID, cName, &errMsgPtr)
            }
            let errMsg = takeCString(errMsgPtr)
            guard status == DB_MTP_OK else {
                throw self.handleErrorStatus(status, message: errMsg ?? "Failed to rename item to \(newName)")
            }

            return try self.metadataSync(handle: handle, parsed: parsed)
        }
    }

    public func delete(itemID: RemoteItemID) async throws {
        guard let parsed = ParsedItemID.parse(itemID) else {
            throw TransferError.itemNotFound(itemID)
        }

        try await executeSerialized { [self] handle in
            let current = try self.metadataSync(handle: handle, parsed: parsed)
            if current.isDirectory {
                let children = try self.listItemsSync(
                    handle: handle,
                    storageID: parsed.storageID,
                    parentObjectID: parsed.objectID,
                    isRoot: false,
                    swiftStorageID: current.storageID
                )
                if !children.isEmpty {
                    throw TransferError.nonEmptyDirectory(itemID)
                }
            }

            var errMsgPtr: UnsafeMutablePointer<CChar>?
            let status = db_mtp_delete_object(handle, parsed.objectID, &errMsgPtr)
            let errMsg = takeCString(errMsgPtr)
            guard status == DB_MTP_OK else {
                throw self.handleErrorStatus(status, message: errMsg ?? "Failed to delete item")
            }
        }
    }

    public func fetchThumbnailData(for itemID: RemoteItemID) async throws -> Data? {
        guard let parsed = ParsedItemID.parse(itemID) else {
            throw TransferError.itemNotFound(itemID)
        }
        if Task.isCancelled {
            throw CancellationError()
        }
        return try await executeSerialized(
            priority: .low,
            shouldAbortBeforeStart: { Task.isCancelled }
        ) { [self] handle in
            var dataPtr: UnsafeMutablePointer<UInt8>?
            var dataSize: Int = 0
            var usedSample = false
            var errMsgPtr: UnsafeMutablePointer<CChar>?

            let status = db_mtp_get_thumbnail(
                handle,
                parsed.objectID,
                &dataPtr,
                &dataSize,
                &usedSample,
                &errMsgPtr
            )
            let errMsg = takeCString(errMsgPtr)
            defer {
                if let dataPtr {
                    db_mtp_free_bytes(dataPtr)
                }
            }

            if status != DB_MTP_OK {
                throw self.handleErrorStatus(status, message: errMsg ?? "Failed to load thumbnail")
            }

            guard let dataPtr, dataSize > 0 else {
                return nil
            }
            return Data(bytes: dataPtr, count: dataSize)
        }
    }

    public func downloadFile(
        itemID: RemoteItemID,
        to localURL: URL,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> URL {
        guard let parsed = ParsedItemID.parse(itemID) else {
            throw TransferError.itemNotFound(itemID)
        }

        let fm = FileManager.default
        let resolved = try CollisionResolver.resolveLocalDestination(
            desiredURL: localURL,
            policy: collisionPolicy,
            fileManager: fm
        )
        if !resolved.shouldTransfer {
            return resolved.url
        }

        if cancellation?.isCancelled == true {
            throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
        }

        let parentDir = resolved.url.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let operationID = UUID()
        let stagingURL = parentDir.appendingPathComponent(".droidbridge-part-\(operationID.uuidString)")

        return try await executeSerialized { [self] handle in
            let meta = try self.metadataSync(handle: handle, parsed: parsed)
            guard !meta.isDirectory else {
                throw TransferError.unsupportedOperation("Use recursive folder download for directories")
            }

            let cancelBox = CancelFlagBox()
            let startedAt = CFAbsoluteTimeGetCurrent()
            let box = ProgressCallbackBox(
                operationID: operationID,
                totalBytes: meta.size,
                startedAt: startedAt,
                token: cancellation,
                handler: progress
            )

            if let cancellation {
                let registered = cancellation.registerCancelHook {
                    cancelBox.cancel()
                    box.notifyCancellingImmediately()
                }
                if !registered {
                    throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
                }
            }

            progress?(
                TransferProgress(
                    operationID: operationID,
                    bytesTransferred: 0,
                    totalBytes: meta.size,
                    elapsedSeconds: 0,
                    state: .pending,
                    isCancelled: false
                )
            )

            let boxPtr = Unmanaged.passUnretained(box).toOpaque()
            var errMsgPtr: UnsafeMutablePointer<CChar>?
            let status = stagingURL.path.withCString { cPath in
                db_mtp_download_file(
                    handle,
                    parsed.objectID,
                    cPath,
                    cancelBox.pointer,
                    cProgressTrampoline,
                    boxPtr,
                    &errMsgPtr
                )
            }
            box.markNativeFinished()
            let errMsg = takeCString(errMsgPtr)

            let localFM = FileManager.default
            if status == DB_MTP_ERR_CANCELLED || (cancellation?.isCancelled == true) {
                let partialExists = localFM.fileExists(atPath: stagingURL.path)
                if partialExists {
                    try? localFM.removeItem(at: stagingURL)
                }
                // Aborting an active MTP GetObject bulk-IN stream can leave the device's bulk pipe
                // out-of-sync until the session is closed and reopened.
                self.stateLock.lock()
                self._state = .recoveryRequired
                self.stateLock.unlock()
                let elapsed = CFAbsoluteTimeGetCurrent() - startedAt
                progress?(
                    TransferProgress(
                        operationID: operationID,
                        bytesTransferred: box.lastReportedBytes,
                        totalBytes: meta.size,
                        elapsedSeconds: elapsed,
                        state: .recoveryRequired,
                        isCancelled: true
                    )
                )
                progress?(
                    TransferProgress(
                        operationID: operationID,
                        bytesTransferred: box.lastReportedBytes,
                        totalBytes: meta.size,
                        elapsedSeconds: elapsed,
                        state: .cancelled,
                        isCancelled: true
                    )
                )
                throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: partialExists ? stagingURL : nil)
            }

            guard status == DB_MTP_OK else {
                try? localFM.removeItem(at: stagingURL)
                progress?(
                    TransferProgress(
                        operationID: operationID,
                        bytesTransferred: box.lastReportedBytes,
                        totalBytes: meta.size,
                        elapsedSeconds: CFAbsoluteTimeGetCurrent() - startedAt,
                        state: .failed,
                        isCancelled: false
                    )
                )
                throw self.handleErrorStatus(status, message: errMsg ?? "Download failed")
            }

            do {
                if localFM.fileExists(atPath: resolved.url.path) {
                    _ = try localFM.replaceItemAt(resolved.url, withItemAt: stagingURL)
                } else {
                    try localFM.moveItem(at: stagingURL, to: resolved.url)
                }
            } catch {
                try? localFM.removeItem(at: stagingURL)
                throw TransferError.ioFailure(code: -1, message: "Failed to finalize downloaded file: \(error.localizedDescription)")
            }

            let elapsed = CFAbsoluteTimeGetCurrent() - startedAt
            progress?(
                TransferProgress(
                    operationID: operationID,
                    bytesTransferred: meta.size,
                    totalBytes: meta.size,
                    elapsedSeconds: elapsed,
                    state: .completed,
                    isCancelled: false
                )
            )
            return resolved.url
        }
    }

    public func uploadFile(
        from localURL: URL,
        toStorage storageID: StorageID,
        parent: RemoteItemID?,
        remoteName: String?,
        collisionPolicy: CollisionPolicy,
        cancellation: TransferCancellationToken?,
        progress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> RemoteItem {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: localURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw TransferError.invalidLocalFile("Source file does not exist or is a directory: \(localURL.path)")
        }

        let desiredName = remoteName ?? localURL.lastPathComponent
        try CollisionResolver.validateItemName(desiredName)

        guard let parsedStorage = ParsedStorageID.parse(storageID) else {
            throw TransferError.storageNotFound(storageID)
        }
        let parsedParent: ParsedItemID?
        if let parent {
            guard let p = ParsedItemID.parse(parent) else {
                throw TransferError.itemNotFound(parent)
            }
            parsedParent = p
        } else {
            parsedParent = nil
        }

        let attrs = try fm.attributesOfItem(atPath: localURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0

        if cancellation?.isCancelled == true {
            throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
        }

        let operationID = UUID()

        return try await executeSerialized { [self] handle in
            let existing = try self.listItemsSync(
                handle: handle,
                storageID: parsedStorage.storageID,
                parentObjectID: parsedParent?.objectID ?? 0,
                isRoot: parsedParent == nil,
                swiftStorageID: storageID
            )

            var finalRemoteName = desiredName
            if let collision = existing.first(where: { CollisionResolver.namesEqual($0.name, desiredName) }) {
                switch collisionPolicy {
                case .fail:
                    throw TransferError.destinationAlreadyExists(desiredName)
                case .skip:
                    return collision
                case .rename:
                    finalRemoteName = CollisionResolver.uniqueName(
                        baseName: desiredName,
                        existingNames: Set(existing.map(\.name)),
                        isDirectory: false
                    )
                case .overwrite:
                    if collision.isDirectory {
                        throw TransferError.destinationAlreadyExists(desiredName)
                    }
                    guard let parsedCollision = ParsedItemID.parse(collision.id) else {
                        throw TransferError.itemNotFound(collision.id)
                    }
                    var delErrPtr: UnsafeMutablePointer<CChar>?
                    let delStatus = db_mtp_delete_object(handle, parsedCollision.objectID, &delErrPtr)
                    let delErr = takeCString(delErrPtr)
                    guard delStatus == DB_MTP_OK else {
                        throw self.handleErrorStatus(delStatus, message: delErr ?? "Failed to replace existing file \(desiredName)")
                    }
                }
            }

            let cancelBox = CancelFlagBox()
            let startedAt = CFAbsoluteTimeGetCurrent()
            let box = ProgressCallbackBox(
                operationID: operationID,
                totalBytes: fileSize,
                startedAt: startedAt,
                token: cancellation,
                handler: progress
            )

            if let cancellation {
                let registered = cancellation.registerCancelHook {
                    cancelBox.cancel()
                    box.notifyCancellingImmediately()
                }
                if !registered {
                    throw TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil)
                }
            }

            progress?(
                TransferProgress(
                    operationID: operationID,
                    bytesTransferred: 0,
                    totalBytes: fileSize,
                    elapsedSeconds: 0,
                    state: .pending,
                    isCancelled: false
                )
            )

            let boxPtr = Unmanaged.passUnretained(box).toOpaque()
            var createdObjectID: UInt32 = 0
            var errMsgPtr: UnsafeMutablePointer<CChar>?

            let status = localURL.path.withCString { cLocalPath in
                finalRemoteName.withCString { cRemoteName in
                    db_mtp_upload_file(
                        handle,
                        cLocalPath,
                        cRemoteName,
                        fileSize,
                        parsedStorage.storageID,
                        parsedParent?.objectID ?? 0,
                        parsedParent == nil,
                        cancelBox.pointer,
                        cProgressTrampoline,
                        boxPtr,
                        &createdObjectID,
                        &errMsgPtr
                    )
                }
            }
            box.markNativeFinished()
            let errMsg = takeCString(errMsgPtr)

            if status == DB_MTP_ERR_CANCELLED || (cancellation?.isCancelled == true) {
                var partialRemoteID: RemoteItemID?
                if createdObjectID != 0 {
                    partialRemoteID = RemoteItemID(
                        ParsedItemID(storageID: parsedStorage.storageID, objectID: createdObjectID).rawString
                    )
                } else if let after = try? self.listItemsSync(
                    handle: handle,
                    storageID: parsedStorage.storageID,
                    parentObjectID: parsedParent?.objectID ?? 0,
                    isRoot: parsedParent == nil,
                    swiftStorageID: storageID
                ) {
                    let oldIDs = Set(existing.map(\.id))
                    partialRemoteID = after.first(where: { $0.name == finalRemoteName && !oldIDs.contains($0.id) })?.id
                }
                progress?(
                    TransferProgress(
                        operationID: operationID,
                        bytesTransferred: box.lastReportedBytes,
                        totalBytes: fileSize,
                        elapsedSeconds: CFAbsoluteTimeGetCurrent() - startedAt,
                        state: .cancelled,
                        isCancelled: true
                    )
                )
                throw TransferError.cancelled(partialRemoteItem: partialRemoteID, localPartialURL: nil)
            }

            guard status == DB_MTP_OK else {
                progress?(
                    TransferProgress(
                        operationID: operationID,
                        bytesTransferred: box.lastReportedBytes,
                        totalBytes: fileSize,
                        elapsedSeconds: CFAbsoluteTimeGetCurrent() - startedAt,
                        state: .failed,
                        isCancelled: false
                    )
                )
                throw self.handleErrorStatus(status, message: errMsg ?? "Upload failed")
            }

            let elapsed = CFAbsoluteTimeGetCurrent() - startedAt
            progress?(
                TransferProgress(
                    operationID: operationID,
                    bytesTransferred: fileSize,
                    totalBytes: fileSize,
                    elapsedSeconds: elapsed,
                    state: .completed,
                    isCancelled: false
                )
            )

            if createdObjectID != 0 {
                let createdParsed = ParsedItemID(storageID: parsedStorage.storageID, objectID: createdObjectID)
                if let fetched = try? self.metadataSync(handle: handle, parsed: createdParsed) {
                    return fetched
                }
                return RemoteItem(
                    id: RemoteItemID(createdParsed.rawString),
                    storageID: storageID,
                    parentID: parent,
                    name: finalRemoteName,
                    isDirectory: false,
                    size: fileSize,
                    modifiedAt: nil
                )
            }

            let after = try self.listItemsSync(
                handle: handle,
                storageID: parsedStorage.storageID,
                parentObjectID: parsedParent?.objectID ?? 0,
                isRoot: parsedParent == nil,
                swiftStorageID: storageID
            )
            if let matched = after.first(where: { $0.name == finalRemoteName }) {
                return matched
            }
            throw TransferError.ioFailure(code: -1, message: "Upload succeeded but remote object handle could not be resolved")
        }
    }

    private func executeSerialized<T: Sendable>(
        priority: SessionOperationPriority = .high,
        shouldAbortBeforeStart: (@Sendable () -> Bool)? = nil,
        _ work: @escaping @Sendable (OpaquePointer) throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let job: @Sendable () -> Void = { [self] in
                if let shouldAbortBeforeStart, shouldAbortBeforeStart() {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                stateLock.lock()
                let currentState = _state
                let handle = nativeHandle
                guard let handle, currentState == .connected else {
                    stateLock.unlock()
                    switch currentState {
                    case .recoveryRequired:
                        continuation.resume(throwing: TransferError.sessionRecoveryRequired("Session requires USB reset recovery before starting new transfers"))
                    case .disconnected:
                        continuation.resume(throwing: TransferError.deviceDisconnected("USB session disconnected"))
                    case .busy:
                        continuation.resume(throwing: TransferError.deviceBusy("Session is busy"))
                    default:
                        continuation.resume(throwing: TransferError.sessionClosed)
                    }
                    return
                }
                _state = .busy
                stateLock.unlock()

                defer {
                    stateLock.lock()
                    if _state == .busy {
                        _state = (nativeHandle != nil) ? .connected : .closed
                    }
                    stateLock.unlock()
                }

                do {
                    let result = try work(handle)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }

            priorityLock.lock()
            switch priority {
            case .high:
                highPriorityQueue.append(job)
            case .low:
                lowPriorityQueue.append(job)
            }
            let shouldScheduleDrain = !isDrainingQueue
            if shouldScheduleDrain {
                isDrainingQueue = true
            }
            priorityLock.unlock()

            if shouldScheduleDrain {
                ioQueue.async { [self] in
                    self.drainPriorityQueues()
                }
            }
        }
    }

    private func drainPriorityQueues() {
        while true {
            priorityLock.lock()
            let nextJob: (@Sendable () -> Void)?
            if !highPriorityQueue.isEmpty {
                nextJob = highPriorityQueue.removeFirst()
            } else if !lowPriorityQueue.isEmpty {
                nextJob = lowPriorityQueue.removeFirst()
            } else {
                nextJob = nil
                isDrainingQueue = false
            }
            priorityLock.unlock()

            guard let nextJob else { return }
            nextJob()
        }
    }

    private func listItemsSync(
        handle: OpaquePointer,
        storageID: UInt32,
        parentObjectID: UInt32,
        isRoot: Bool,
        swiftStorageID: StorageID
    ) throws -> [RemoteItem] {
        var itemsPtr: UnsafeMutablePointer<db_mtp_item_info_t>?
        var count: Int32 = 0
        var errMsgPtr: UnsafeMutablePointer<CChar>?

        let status = db_mtp_list_items(
            handle,
            storageID,
            parentObjectID,
            isRoot,
            &itemsPtr,
            &count,
            &errMsgPtr
        )
        let errMsg = takeCString(errMsgPtr)
        defer {
            if let itemsPtr {
                db_mtp_free_items(itemsPtr, count)
            }
        }

        if status != DB_MTP_OK {
            throw handleErrorStatus(status, message: errMsg ?? "Failed to list directory items")
        }

        var items: [RemoteItem] = []
        if let itemsPtr, count > 0 {
            items.reserveCapacity(Int(count))
            for i in 0..<Int(count) {
                items.append(convertItem(itemsPtr[i], swiftStorageID: swiftStorageID))
            }
        }
        return items
    }

    private func metadataSync(handle: OpaquePointer, parsed: ParsedItemID) throws -> RemoteItem {
        var item = db_mtp_item_info_t()
        var errMsgPtr: UnsafeMutablePointer<CChar>?

        let status = db_mtp_get_item_metadata(handle, parsed.objectID, &item, &errMsgPtr)
        let errMsg = takeCString(errMsgPtr)
        defer { db_mtp_free_item_fields(&item) }

        if status != DB_MTP_OK {
            throw handleErrorStatus(status, message: errMsg ?? "Failed to fetch metadata")
        }

        let storageID = StorageID(ParsedStorageID(storageID: item.storage_id).rawString)
        return convertItem(item, swiftStorageID: storageID)
    }

    private func convertItem(_ cItem: db_mtp_item_info_t, swiftStorageID: StorageID) -> RemoteItem {
        let itemParsed = ParsedItemID(storageID: cItem.storage_id, objectID: cItem.item_id)
        let parentID: RemoteItemID?
        if cItem.parent_id == 0 || cItem.parent_id == UInt32.max {
            parentID = nil
        } else {
            parentID = RemoteItemID(ParsedItemID(storageID: cItem.storage_id, objectID: cItem.parent_id).rawString)
        }
        let filename = cItem.filename.map { String(cString: $0) } ?? "(unnamed)"
        let modifiedAt: Date? = cItem.modification_date > 0
            ? Date(timeIntervalSince1970: TimeInterval(cItem.modification_date))
            : nil
        let mediaKind: RemoteMediaKind
        switch cItem.kind {
        case DB_MTP_KIND_FOLDER:
            mediaKind = .folder
        case DB_MTP_KIND_IMAGE:
            mediaKind = .image
        case DB_MTP_KIND_VIDEO:
            mediaKind = .video
        case DB_MTP_KIND_AUDIO:
            mediaKind = .audio
        case DB_MTP_KIND_DOCUMENT:
            mediaKind = .document
        default:
            mediaKind = cItem.is_directory ? .folder : .other
        }
        return RemoteItem(
            id: RemoteItemID(itemParsed.rawString),
            storageID: swiftStorageID,
            parentID: parentID,
            name: filename,
            isDirectory: cItem.is_directory,
            size: cItem.filesize,
            modifiedAt: modifiedAt,
            mediaKind: mediaKind
        )
    }

    private func handleErrorStatus(_ status: db_mtp_status_t, message: String) -> TransferError {
        if status == DB_MTP_ERR_USB_DISCONNECTED || status == DB_MTP_ERR_NO_DEVICE {
            stateLock.lock()
            let handle = nativeHandle
            nativeHandle = nil
            _state = .disconnected
            stateLock.unlock()

            if let handle {
                db_mtp_close_session(handle)
            }
            onRelease(deviceInfo.id)
            return .deviceDisconnected(message)
        }
        return mapBridgeError(status: status, message: message)
    }
}

private func takeCString(_ ptr: UnsafeMutablePointer<CChar>?) -> String? {
    guard let ptr else { return nil }
    let str = String(cString: ptr)
    db_mtp_free_string(ptr)
    return str
}

private func mapBridgeError(status: db_mtp_status_t, message: String) -> TransferError {
    switch status {
    case DB_MTP_ERR_NO_DEVICE:
        return .deviceUnavailable(message)
    case DB_MTP_ERR_CONNECTING:
        return .sessionOpenFailed(attempts: 1, underlying: message)
    case DB_MTP_ERR_USB_DISCONNECTED:
        return .deviceDisconnected(message)
    case DB_MTP_ERR_STORAGE_FULL:
        return .storageFull
    case DB_MTP_ERR_CANCELLED:
        return .cancelled(partialRemoteItem: nil, localPartialURL: nil)
    case DB_MTP_ERR_NOT_FOUND:
        return .itemNotFound(RemoteItemID(message))
    case DB_MTP_ERR_INVALID_ARG:
        return .invalidItemName(message)
    case DB_MTP_ERR_PTP, DB_MTP_ERR_GENERAL, DB_MTP_OK:
        return .ioFailure(code: Int32(status.rawValue), message: message)
    default:
        return .ioFailure(code: Int32(status.rawValue), message: message)
    }
}
